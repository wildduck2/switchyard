---
id: reading-the-release-notes
title: Reading the release notes
objective: Read a release note entry, and decide whether a minor release matters for your cluster.
objectives:
  - Find the release notes in the source tree and read the terms the appendix sets for them.
  - Read a Migration section, and follow its chain back through the releases you skipped.
  - Read one entry in source, with the comment that names every branch and commit.
  - Prove the minor-release compatibility promise from the two version numbers the server reports.
---

The server on this node is 18.6. The 6 is the part of that number this lesson
is about.

Five lessons of this module have read the tree, built it, run both test suites
and read the manual. What none of them has asked is the question an operator
asks several times a year and nobody else ever asks: 18.6 is out, should I
install it, and what happens to my cluster if I do.

That question has a written answer, and the answer is in the tree you have
already unpacked. `doc/src/sgml/release-18.sgml` is thirteen and a half
thousand lines of DocBook holding every change in every 18.x release, one
entry per change, each with the name of the developer who wrote it and - in a
comment that no reader of the manual ever sees - the exact commit hash on every
branch it was applied to. It is the most operationally useful file in the
whole tree and it is the one most people read as a web page once and forget.

Three things are worth getting out of it, and the third is the one that
matters at two in the morning.

The first is how to read one entry. An entry is three or four sentences, a
name in brackets, and sometimes a `(CVE-...)` at the end. Underneath the
rendering there is more: who wrote it, which branches it went to, and a link
per branch. Once you can read the source of an entry you can tell a fix that
touched your version from a fix that only touched the branch above it.

The second is how to read a release as a whole. Each minor release opens with
a section called Migration, and that section is the entire answer to "is this
one safe". Most of the time it is one line saying a dump and restore is not
required. Sometimes it is five paragraphs telling you to reindex. The
difference is the difference between an unattended upgrade and an evening's
work, and it is three lines of reading.

The third is the promise underneath all of it, which is that a minor release
never changes the on-disk format. The manual states it in one paragraph. This
lesson does not take the paragraph's word for it - it finds the two numbers in
the source that would have to change if the promise were broken, and asks the
running server for both.

## The lab

A folder with the tarball unpacked in it, and the course cluster running
beside it as usual. Nothing in this lesson starts a server of its own.

```console runnable
$ cd /home/learner/lab/rn && ls -F && printf "tree %s MB   archive %s MB\n" "$(du -sm postgresql-18.6 | cut -f1)" "$(du -sm /home/learner/lab/rn-src/postgresql-18.6.tar.gz | cut -f1)"
postgresql-18.6/
tree 155 MB   archive 29 MB
```

The tree is the same 18.6 the node is running, which is the whole point: every
count read out of `release-18.sgml` is a count about the server answering on
the socket.

```console runnable
$ psql -tAc "select version()" && psql -tAc "show server_version" && psql -tAc "show server_version_num" && pg_config --version && psql --version
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
180006
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
psql (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

Five readings of one release and they do not all say the same thing. The
function and the two settings agree on 18.6; `server_version_num` is the one
to use in a script, because 180006 compares with `>=` and "18.6" does not.
The parenthesis is the packager's, and the section on the Ubuntu string comes
back to it.

## Where the notes live

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && ls -1 release*.sgml && wc -l release*.sgml | expand -t 8
release-18.sgml
release.sgml
 13518 release-18.sgml
    84 release.sgml
 13602 total
```

Two files. The small one is the appendix; the big one is this branch's
releases. Thirteen and a half thousand lines for one major release's worth of
minor releases.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && grep -n release filelist.sgml && grep -n "&release;" postgres.sgml
182:<!ENTITY release    SYSTEM "release.sgml">
183:<!ENTITY release-18 SYSTEM "release-18.sgml">
278:  &release;
```

`filelist.sgml` declares an entity per file and `postgres.sgml` pulls in the
appendix at line 278, which is the arrangement the previous lesson read. The
appendix then pulls in the branch file. So the notes reach the book through two
levels of entity, and the reason for that is written down a few lines further
on.

## What the appendix says the notes are

Four paragraphs, and they are the terms of the document. Read them once and a
lot of later confusion never happens.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "28,36p" release.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
The release notes contain the significant changes in each PostgreSQL
release, with major features and migration issues listed at the top. The
release notes do not contain changes that affect only a few users or
changes that are internal and therefore not user-visible. For example, the
optimizer is improved in almost every release, but the improvements are
usually observed by users as simply faster queries.
```

That is the first thing to hold on to: the notes are a selected list, not a
complete one, and the selection criterion is whether a user can see the change.
"The optimizer is improved in almost every release" is the project telling you
in advance that a release which looks thin is not a release in which nothing
happened.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "38,46p" release.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
A complete list of changes for each release can be obtained by viewing the
Git logs for each release. The pgsql-committers email list records all
source code changes as well. There is also a web interface that shows
changes to specific files.
```

And here is where the complete list lives, which is the git log. The notes are
a summary with a pointer to the primary source, and the pointer is not
decorative - the section on commit links is about following it.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "48,52p" release.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
The name appearing next to each item represents the major developer for
that item. Of course all changes involve community discussion and patch
review, so each item is truly a community effort.
```

One name per item, and the paragraph exists to stop you reading it as sole
authorship. It is the major developer for that item.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "54,61p" release.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
Section markers (S) in the release notes link to gitweb pages which show
the primary git commit messages and source tree changes responsible for the
release note item. There might be additional git commits which are not
shown.
```

The section marker is the link to the commit. On the website it is a small
section sign; this course is ASCII, so the probe renders it as `S`, which is
why that sentence has an `(S)` in it. The last sentence is the honest one:
there might be additional git commits which are not shown.

## One file per branch, and why

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "63,73p" release.sgml
<!--
  When beginning a new major-release series, create a new release-NN.sgml
  file, removing the previous one, and change the &-reference here.
  Don't forget to update filelist.sgml.

  The reason for keeping each branch's release notes in a differently-named
  file is to reduce confusion when preparing minor-release updates.
  All the active branches have to be edited concurrently when doing that.
-->

&release-18;
```

That comment is never rendered. It is instructions to the committer, and it
answers a question you would otherwise have to guess at: why is this
`release-18.sgml` rather than a single `release.sgml` with everything in it?
Because a minor release is prepared on every active branch at once, by
different people, in the same week. Separate files per branch means those
edits do not collide. The naming is a merge-conflict avoidance measure, which
is a very ordinary engineering reason for a documentation layout.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "75,82p" release.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
Prior Releases
Release notes for prior release branches can be found at
https://www.postgresql.org/docs/release/
```

And the older branches' notes are not in the tree at all. They are on the
website. A tree gives you your own branch's history and nothing before it.

## The six releases in one file

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && awk '/<sect1 id="release-18/{ln=NR; id=$0; sub(/.*id="/,"",id); sub(/">.*/,"",id); f=1} f && /<para>2[0-9][0-9][0-9]-[0-9][0-9]-/{d=$0; gsub(/[^0-9-]/,"",d); printf "%-6s %-16s %s\n", ln, id, d; f=0}' release-18.sgml
4      release-18-6     2026-08-13
3604   release-18-4     2026-05-14
5475   release-18-3     2026-02-26
5754   release-18-2     2026-02-12
7551   release-18-1     2025-11-13
8740   release-18       2025-09-25
```

Six `sect1` sections, newest first, each with its date in its first paragraph.
That is the shape of the file: 18.0 at the bottom on 2025-09-25 and 18.6 at the
top on 2026-08-13, with everything between them stacked in reverse order.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && awk '/<para>2[0-9][0-9][0-9]-[0-9][0-9]-/{d=$0; gsub(/[^0-9-]/,"",d); n++; v[n]=d} END{for (i=n; i>1; i--) printf "%s to %s\n", v[i], v[i-1]}' release-18.sgml
2025-09-25 to 2025-11-13
2025-11-13 to 2026-02-12
2026-02-12 to 2026-02-26
2026-02-26 to 2026-05-14
2026-05-14 to 2026-08-13
```

Read the other way round, those dates are the release cadence. Roughly three
months, except for the pair two weeks apart in February, which is what a
release that had to be followed immediately by another looks like from the
outside.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "12,22p" release-18.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
This release contains a variety of fixes from 18.4. For information about
new features in major release 18, see [release-18].
Note: 18.5 was never released, due to a regression discovered post-wrap.
```

And there is the gap, written down by the project in the file itself. Six
releases numbered 18.0 to 18.6 is seven numbers, and 18.5 is the one that is
missing. The note says why: it was never released, due to a regression
discovered post-wrap. "Wrap" is the point at which the tarballs are built; a
release that is wrapped and then withdrawn still consumes its version number,
because the number has already been stamped into the source. So a version
number that does not exist is not an error in your records, and the manual
tells you so in one line rather than leaving you to wonder.

## The shape of a release

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && grep -n "<sect2 id=" release-18.sgml | expand -t 4
23:  <sect2 id="release-18-6-migration">
53:  <sect2 id="release-18-6-changes">
3618:  <sect2 id="release-18-4-migration">
3631:  <sect2 id="release-18-4-changes">
5489:  <sect2 id="release-18-3-migration">
5502:  <sect2 id="release-18-3-changes">
5768:  <sect2 id="release-18-2-migration">
5782:  <sect2 id="release-18-2-changes">
7565:  <sect2 id="release-18-1-migration">
7573:  <sect2 id="release-18-1-changes">
8748:  <sect2 id="release-18-highlights">
9091:  <sect2 id="release-18-changes">
12998:  <sect2 id="release-18-acknowledgements">
```

Thirteen `sect2` sections for six releases. Each minor release has exactly two,
Migration and Changes, which is the whole structure: what you must do, then
what was done. 18.0 is the odd one with three - highlights, changes,
acknowledgements - because a major release is a different kind of document.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && awk '/<sect1 id="release-18/{s=$0; sub(/.*id="/,"",s); sub(/">.*/,"",s)} /<listitem>/{c[s]++} END{for (k in c) printf "%-16s %s items\n", k, c[k]}' release-18.sgml | sort
release-18       218 items
release-18-1     53 items
release-18-2     75 items
release-18-3     9 items
release-18-4     74 items
release-18-6     140 items
```

Five hundred and sixty nine items over six releases, and the distribution is
the thing to notice. 18.0's two hundred and eighteen are the features of a
major release. 18.6's one hundred and forty are bug fixes and security fixes
accumulated over three months. And 18.3 has nine, which is the signature of a
release made quickly for a specific reason - two weeks after 18.2, nine items.

## The section that answers the question

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "23,51p" release-18.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
Migration to Version 18.6
A dump/restore is not required for those running 18.X.
However, the first three security entries below describe configuration
adjustments and data cleanups that you may need to make after updating.
Also, if you have any GIN indexes, see the changelog entry below about
possibly-corrupt reltuples values for their tables.
Also, if you use contrib/btree_gist or contrib/ltree, you may need to
reindex indexes made with those extensions; see the relevant entries below.
Also, if you are upgrading from a version earlier than 18.2, see
[release-18-2].
```

That is the whole of the Migration section for 18.6, and it is the three lines
of reading promised at the top. The first line is the good news and it is the
line you are looking for: a dump/restore is not required. After that come the
four exceptions, and each one is a conditional - if you use GIN indexes, if you
use `btree_gist` or `ltree`, if you are coming from earlier than 18.2. None of
them is a reason not to upgrade. All of them are work to schedule afterwards.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && printf "paragraphs %s  of which advisories %s\n" "$(sed -n '23,51p' release-18.sgml | grep -c '<para>')" "$(sed -n '23,51p' release-18.sgml | grep -c '^    However,\|^    Also,')"
paragraphs 5  of which advisories 4
```

Five paragraphs, four of which are advisories. Compare that with the releases
below it.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "5768,5781p" release-18.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
Migration to Version 18.2
A dump/restore is not required for those running 18.X.
However, if you have any indexes on ltree columns, it may be necessary to
reindex them after updating. See the sixth changelog entry below.
```

18.2 wants `ltree` indexes reindexed, and points at the sixth entry rather than
describing the problem, which is how these sections work: the Migration section
is an index into the Changes section.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "7565,7572p" release-18.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
Migration to Version 18.1
A dump/restore is not required for those running 18.X.
```

18.1 is the shape most minor releases have. One line. Nothing to do.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "5489,5501p" release-18.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
Migration to Version 18.3
A dump/restore is not required for those running 18.X.
However, if you are upgrading from a version earlier than 18.2, see
[release-18-2].
```

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "3618,3630p" release-18.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
Migration to Version 18.4
A dump/restore is not required for those running 18.X.
However, if you are upgrading from a version earlier than 18.2, see
[release-18-2].
```

And the two in between both carry the same forward reference to 18.2. Read the
four of them in order and you have the actual upgrade rule for this branch: if
you are on anything before 18.2 and you jump to 18.6, the work you have to do
is 18.2's work as well as 18.6's. The notes chain backwards on purpose, and a
cluster that skipped four releases has to read all four Migration sections, not
just the newest. That sentence is the single most useful thing in the lesson.

## One item, in source

Now one entry read from the inside. This is the `pgcrypto` fix from 18.6, and
the first twenty lines of it never reach a reader of the manual.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "118,137p" release-18.sgml
    <listitem>
<!--
Author: Daniel Gustafsson <dgustafsson@postgresql.org>
Branch: master [d0ecee6de] 2026-08-10 06:37:50 -0700
Branch: REL_19_STABLE [ba207f58f] 2026-08-10 06:38:06 -0700
Branch: REL_18_STABLE [fe32b10fc] 2026-08-10 06:38:13 -0700
Branch: REL_17_STABLE [b05cfc693] 2026-08-10 06:38:19 -0700
Branch: REL_16_STABLE [6ca6023ca] 2026-08-10 06:38:25 -0700
Branch: REL_15_STABLE [472ef7e4a] 2026-08-10 06:38:31 -0700
Branch: REL_14_STABLE [7e29eb6f4] 2026-08-10 06:38:37 -0700
Author: Jacob Champion <jchampion@postgresql.org>
Branch: master [49e795414] 2026-08-10 06:37:50 -0700
Branch: REL_19_STABLE [d97b3f58c] 2026-08-10 06:38:06 -0700
Branch: REL_18_STABLE [4c5128ca0] 2026-08-10 06:38:13 -0700
Branch: REL_17_STABLE [7eed42aa8] 2026-08-10 06:38:19 -0700
Branch: REL_16_STABLE [ba2a63faf] 2026-08-10 06:38:25 -0700
Branch: REL_15_STABLE [953be116c] 2026-08-10 06:38:31 -0700
Branch: REL_14_STABLE [e2c48c81f] 2026-08-10 06:38:37 -0700
-->
     <para>
```

That is a comment, and it is the part of a release note that an operator almost
never sees and would benefit most from seeing. Two authors. Fourteen branch
lines - seven per author - each naming a branch, a commit hash in brackets, and
the timestamp the commit landed. Read the branch list and you know the scope of
the fix without asking anybody: `master`, then 19, 18, 17, 16, 15 and 14, all
within a minute of each other on the same morning. A fix back-patched to six
stable branches in one sitting is a security fix, and the timestamps say it was
co-ordinated.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "138,182p" release-18.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
Fix contrib/pgcrypto's PGP encryption to detect unsupported ciphers (Daniel
Gustafsson) S S
Previously, if OpenSSL rejected the requested cipher (for example, because
it is running in FIPS mode, or the legacy provider hasn't been loaded),
pgcrypto failed to notice the failure and simply XOR'd the non-encrypted
block with the plaintext, rendering the encryption trivially breakable.
This will typically occur with deprecated or non-FIPS cipher algorithms
(cipher-algo=blowfish/bf, twofish, cast5, or 3des).
By default, pgcrypto will now fail to decrypt any messages that were
affected in this way. To allow retrieval of such data, a new option
ignore-cipher-failure has been added to pgp_pub_decrypt() and
pgp_sym_decrypt(). Setting ignore-cipher-failure=1 will restore their
previous behavior, allowing the faulty encryption wrapper to be stripped
off:
pgp_sym_decrypt(encrypted_column, any key, 'ignore-cipher-failure=1')
Once the affected messages are identified and stripped of their wrappers,
they can then be re-encrypted with a modern algorithm. It is important
however that the behavior of OpenSSL be the same as it was when the faulty
messages were created: if the set of unsupported algorithms is not the
same, this approach will not work. See the documentation for
ignore-cipher-failure.
The PostgreSQL Project thanks Shishir Sharma for reporting this problem.
(CVE-2026-14663)
```

And that is what the manual shows. Three paragraphs, two names, a code example,
the thanks to the reporter and the CVE. It is a good entry to read in full
because it is the shape of a bad bug: the cipher was rejected, the failure was
not noticed, and the data was XOR'd with the plaintext instead of encrypted.
The entry tells you what breaks when you install the fix - messages encrypted
by the broken code will no longer decrypt - and gives you the option that
restores the old behaviour so you can get the data back out. An entry that
changes behaviour is expected to say what to do about it.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && printf "lines %s  comment %s  rendered paragraphs %s  authors %s  branch lines %s  commit links %s\n" "$(sed -n '118,182p' release-18.sgml | grep -c '')" "$(sed -n '118,137p' release-18.sgml | grep -c '')" "$(sed -n '138,182p' release-18.sgml | grep -c '<para>')" "$(sed -n '118,137p' release-18.sgml | grep -c '^Author:')" "$(sed -n '118,137p' release-18.sgml | grep -c '^Branch:')" "$(sed -n '138,182p' release-18.sgml | grep -c 'commit_baseurl')"
lines 65  comment 20  rendered paragraphs 3  authors 2  branch lines 14  commit links 2
```

Sixty five lines, of which twenty are the comment nobody renders and
forty five are the entry. Two commit links in the rendered half against
fourteen branch lines in the comment: the comment records every branch, and the
rendering links only the two that matter for this branch - the 18 commit and
the one beside it.

## The links back to the commits

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && printf "section markers %s  commit_baseurl uses %s  declared in %s\n" "$(grep -c '&sect;' release-18.sgml)" "$(grep -c commit_baseurl release-18.sgml)" "$(grep -l commit_baseurl *.sgml | paste -sd' ' -)"
section markers 760  commit_baseurl uses 760  declared in postgres.sgml release-18.sgml
```

Seven hundred and sixty section markers and seven hundred and sixty uses of
`commit_baseurl`, which is the same number because they are the same thing.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && grep -n "commit_baseurl;" release-18.sgml | sed -n "1,4p" | sed "s/^ *//" | cut -c1-86
78:      <ulink url="&commit_baseurl;2a29b607d">&sect;</ulink>
79:      <ulink url="&commit_baseurl;82fd68801">&sect;</ulink>
140:      <ulink url="&commit_baseurl;fe32b10fc">&sect;</ulink>
141:      <ulink url="&commit_baseurl;4c5128ca0">&sect;</ulink>
```

That is the construction. A `ulink` whose URL is the base entity plus a short
hash, and whose visible text is the section sign. Which means the release notes
contain seven hundred and sixty one-click routes from a sentence in the manual
to the commit that caused it.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && grep -n "commit_baseurl" postgres.sgml | expand -t 4
12:<!ENTITY commit_baseurl "https://postgr.es/c/">
```

And the base is one entity declared in the book. `https://postgr.es/c/` plus an
abbreviated hash is the project's own commit redirector. Change that one line
and every link in the release notes moves - which is why it is an entity and
not seven hundred and sixty copies of a URL.

## The first item of 18.6, and the parameter it brought

Items within a release are not in chronological order. The first one in the
Changes section is first because the project put it first, and for a release
whose Migration section talks about security entries, the first item is the one
to read.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "75,116p" release-18.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
Restrict logical decoding output plugins to the set specified by a new
server parameter output_plugin_libraries (Jacob Champion) S S
Previously, a replication user could select any loadable library for
logical decoding, allowing exploits of various sorts. To allow locking this
down without breaking setups that worked before, introduce a whitelist of
allowed output plugins.
By default, only the output plugins shipped as part of PostgreSQL (pgoutput
and test_decoding) are included in output_plugin_libraries. Installations
that rely on other output plugins must add them after updating the server,
for example
output_plugin_libraries = 'pgoutput, test_decoding, my_trusted_decoder'
Additionally, pg_upgrade --check will fail if the output_plugin_libraries
parameter on the new cluster does not permit the plugins of logical
replication slots on the old cluster, when migrating from versions 17 and
later. Make necessary additions to the new cluster's setting before
performing pg_upgrade.
The PostgreSQL Project thanks Vladimir Tokarev and Yu Kunpeng for reporting
this problem. (CVE-2026-6471)
```

A new server parameter, in a minor release. That is worth stopping on, because
the previous section's promise was that minor releases do not change the
storage format - and this one adds a GUC. The two are not in conflict: a new
parameter is a new name in a view, not a new byte on disk. The entry also tells
you the exact operational consequence, which is that `pg_upgrade --check` will
now fail if the new cluster's setting does not permit the plugins your old
cluster's slots use.

```console runnable
$ psql -tAc "select name, setting, context, short_desc from pg_settings where name = 'output_plugin_libraries'" | tr '|' '\n'
output_plugin_libraries
pgoutput, test_decoding
superuser
Lists libraries that may be named as logical decoding output plugins.
```

And there it is on the running server, with the default the entry describes.
This is the loop that makes the notes worth reading as source: an entry in a
file in the tarball, and the thing it describes answering a query on the socket.
Anyone using a third-party output plugin and upgrading to 18.6 without reading
that entry loses their replication.

## Who wrote it

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && printf "author lines %s  distinct authors %s\n" "$(grep -c '^Author:' release-18.sgml)" "$(grep '^Author:' release-18.sgml | sort -u | grep -c '')"
author lines 701  distinct authors 30
```

Seven hundred and one names on five hundred and sixty nine items, from thirty
distinct people. More names than items because an item can have several.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && grep "^Author:" release-18.sgml | sed "s/^Author: //; s/ <.*//" | iconv -f UTF-8 -t ASCII//TRANSLIT | sort | uniq -c | sort -rn | sed -n "1,12p"
    100 Tom Lane
     88 Michael Paquier
     56 Nathan Bossart
     46 Fujii Masao
     39 Heikki Linnakangas
     37 David Rowley
     36 Alvaro Herrera
     35 Peter Eisentraut
     29 Richard Guo
     26 Jeff Davis
     25 Amit Kapila
     22 Masahiko Sawada
```

Thirty people wrote a year of one branch's history and the top two wrote a
quarter of it. This is not a statistic to do anything with; it is context for
reading a name in brackets. When the same handful of names appears beside most
of the fixes you are installing, "community effort" and "small number of very
active committers" are both true at once.

## Which branches it went to

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && grep "^Branch:" release-18.sgml | awk '{print $2}' | sort | uniq -c | sort -rn
    438 REL_18_STABLE
    427 master
    336 REL_17_STABLE
    287 REL_16_STABLE
    253 REL_15_STABLE
    230 REL_14_STABLE
     99 REL_19_STABLE
     28 REL_13_STABLE
```

Two thousand and ninety eight branch lines over five hundred and sixty nine
items, which is about three and a half branches per item. The distribution
reads as a support policy: `REL_18_STABLE` has the most because this is the 18
notes, `master` is right behind it because almost everything is fixed on master
first, and then the count falls away down the older branches - 17, 16, 15, 14 -
until 13 has twenty eight, which is a branch near the end of its five years.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && printf "branch lines %s  distinct commit hashes %s\n" "$(grep -c '^Branch:' release-18.sgml)" "$(grep '^Branch:' release-18.sgml | grep -o '\[[0-9a-f]*\]' | sort -u | grep -c '')"
branch lines 2098  distinct commit hashes 2095
```

Two thousand and ninety eight lines and two thousand and ninety five distinct
hashes, so three hashes appear twice. A commit listed under two items is a
commit that fixed two things the notes chose to describe separately.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && grep '^Branch:' release-18.sgml | awk '{for (i=1; i<=NF; i++) if ($i ~ /^20[0-9][0-9]-/) {print $i; break}}' | sort | sed -n '1p;$p'
2025-06-24
2026-08-11
```

The oldest commit named anywhere in the 18 notes is from June 2025, three
months before 18.0 shipped, and the newest is two days before 18.6's date. The
file spans fourteen months of commits.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && printf "branch lines naming a release tag %s\n" "$(grep -c '^Branch: .*Release:' release-18.sgml)" && grep -m2 '^Branch: .*Release:' release-18.sgml
branch lines naming a release tag 73
Branch: master Release: REL_19_BR [1fbe2066d] 2026-06-05 12:08:05 -0500
Branch: master Release: REL_19_BR [b43f8aa4c] 2026-06-24 08:59:22 +0900
```

And seventy three of those branch lines carry a third field. `Release:
REL_19_BR` marks a commit that landed on `master` before the 19 branch was cut
from it, which is how the notes record that a change is in 19 without naming a
19 branch that did not exist yet.

## The security half

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && printf "CVE mentions %s  distinct %s  items thanking a reporter %s\n" "$(grep -c CVE- release-18.sgml)" "$(grep -o 'CVE-[0-9]*-[0-9]*' release-18.sgml | sort -u | grep -c '')" "$(grep -c 'Project thanks' release-18.sgml)"
CVE mentions 55  distinct 47  items thanking a reporter 49
```

Fifty five mentions of forty seven distinct CVEs, and forty nine items thanking
somebody for reporting a problem. Forty nine reported bugs in five hundred and
sixty nine items is the proportion of this branch's year that came from outside.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && awk '/<sect1 id="release-18/{s=$0; sub(/.*id="/,"",s); sub(/">.*/,"",s)} /CVE-/{n=gsub(/CVE-/,"&"); c[s]+=n} END{for (k in c) printf "%-16s %s\n", k, c[k]}' release-18.sgml | sort
release-18-1     2
release-18-2     5
release-18-3     2
release-18-4     14
release-18-6     32
```

And the distribution is the part to read. 18.6 has thirty two CVE mentions and
18.4 has fourteen; 18.1 and 18.3 have two each. A minor release with thirty two
CVEs in it is a security release, and it is also the release whose Migration
section has four advisories, which is not a coincidence: security fixes are the
ones most likely to change behaviour you were relying on.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && grep -o "CVE-[0-9]*-[0-9]*" release-18.sgml | sort -u | paste -sd" " - | fold -s -w 76 | sed "s/ *$//"
CVE-2025-12817 CVE-2025-12818 CVE-2025-8714 CVE-2026-14662 CVE-2026-14663
CVE-2026-14664 CVE-2026-14666 CVE-2026-14668 CVE-2026-14669 CVE-2026-14670
CVE-2026-14671 CVE-2026-14672 CVE-2026-14673 CVE-2026-14676 CVE-2026-14677
CVE-2026-14678 CVE-2026-14679 CVE-2026-14680 CVE-2026-14681 CVE-2026-15741
CVE-2026-15742 CVE-2026-16238 CVE-2026-16239 CVE-2026-16241 CVE-2026-18024
CVE-2026-18408 CVE-2026-19385 CVE-2026-2003 CVE-2026-2004 CVE-2026-2005
CVE-2026-2006 CVE-2026-2007 CVE-2026-6464 CVE-2026-6469 CVE-2026-6470
CVE-2026-6471 CVE-2026-6472 CVE-2026-6473 CVE-2026-6474 CVE-2026-6475
CVE-2026-6476 CVE-2026-6477 CVE-2026-6478 CVE-2026-6479 CVE-2026-6575
CVE-2026-6637 CVE-2026-6638
```

Forty seven identifiers, and two of them are 2025 numbers appearing in a 2026
release, which is what a CVE assigned before the fix shipped looks like.

## Which of these are about my cluster

The real question is never "what changed" but "what changed in the part I use".
A grep over the file answers it in one line per feature.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && for K in "logical replication" "partition" "GIN" "pgcrypto" "btree_gist" "ltree" "autovacuum" "pg_dump" "pg_upgrade"; do printf "%-22s %s\n" "$K" "$(grep -ci "$K" release-18.sgml)"; done
logical replication    16
partition              52
GIN                    57
pgcrypto               19
btree_gist             7
ltree                  11
autovacuum             16
pg_dump                25
pg_upgrade             29
```

That is the whole method. If your application does not use `ltree` you can
stop reading about `ltree`; if it is built on logical replication, sixteen
mentions are sixteen paragraphs to read. `GIN` at fifty seven and `partition`
at fifty two are the two subsystems that changed most in this branch's year.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && grep -n -i "reltuples" release-18.sgml | sed -n "1,6p" | sed "s/^ *//" | cut -c1-86
37:    about possibly-corrupt <structfield>reltuples</structfield> values for
1087:      <structname>pg_class</structname>.<structfield>reltuples</structfield>
1095:      for <structfield>reltuples</structfield>, even Infinity or NaN.
1100:      will be needed to reset <structfield>reltuples</structfield> to
1103:      their <structfield>reltuples</structfield> entries look sane.
1106:SELECT DISTINCT t.oid::regclass, t.reltuples
```

And this is what following one of them looks like. The Migration section
mentioned possibly-corrupt `reltuples`; six lines in the file carry the word,
one of them in the migration paragraph and the rest in the entry it points at.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "1085,1105p" release-18.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
Ensure that parallel GIN index builds update the table's pg_class.reltuples
value correctly (Jan Nidzwetzki, Tomas Vondra) S
A parallel worker could report an uninitialized value for the number of
rows it processed, leading to a bogus value for reltuples, even Infinity or
NaN. Such values could lead to subsequent autovacuum and autoanalyze
operations never deciding that the table needs to be processed. If so, the
situation will not self-heal. A manual ANALYZE command, or creation of
another index, will be needed to reset reltuples to the correct value. If
you have any tables with GIN indexes, it's recommended to check to see if
their reltuples entries look sane. A query such as this may be helpful:
```

That entry is a good one to read carefully because it is the kind of bug that
does not announce itself. A parallel GIN index build wrote a nonsense row count
- possibly `Infinity` or `NaN` - and the consequence is not a wrong answer but
an absence: autovacuum looks at the table, decides it does not need processing,
and never touches it again. The entry says it plainly: the situation will not
self-heal. Installing the fix stops it happening again and does nothing about
the tables already affected, which is why the Migration section tells you to go
and look. The entry even hands you the query.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "3218,3231p" release-18.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
In contrib/btree_gist, fix NaN handling in the float4 and float8 opclasses
(Bill Kim, Tom Lane) S
Comparisons, as well as the GiST penalty and distance functions, did not
account for NaN and would give the wrong answer when handed one. It is
recommended to reindex btree_gist indexes on float columns after installing
this update, if there is any possibility that there are NaN entries in
those columns.
```

And the other advisory is the one that costs an outage window. `NaN` was
compared wrongly in `btree_gist`'s float opclasses, so an index built over a
column that might contain `NaN` has wrong entries in it and has to be rebuilt.
Note what the entry does not say: it does not say reindex everything. It says
reindex `btree_gist` indexes on float columns, if there is any possibility of
`NaN`. The precision is the useful part - it is the difference between
rebuilding four indexes and rebuilding four thousand.

## A small release, whole

Nine items is short enough to read in full, so here is 18.3 entire, with the
markup stripped and each item's first paragraph on one line.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && awk 'NR>=5502 && NR<=5753 {if (/<listitem>/) {p=1; t=""; next} if (p && /<para>/) {q=1; next} if (q && /<\/para>/) {gsub(/  +/," ",t); print t; q=0; p=0; next} if (q) {gsub(/<[^>]*>/,""); gsub(/&[a-z]*;/,""); gsub(/^ +| +$/,""); t = (t == "" ? $0 : t " " $0)}}' release-18.sgml | sed "s/ *$//" | fold -s -w 76 | sed "s/ *$//"
Fix failure after replaying a multixid truncation record from WAL that was
generated by an older minor version (Heikki Linnakangas)
Avoid incorrect complaint of invalid encoding when substring() is applied
to toasted data (Noah Misch)
Fix oversight in the fix for CVE-2026-2007 (Zsolt Parragi)
Fix the volatility marking of json_strip_nulls() and jsonb_strip_nulls()
(Andrew Dunstan)
Fix computation of the set of potentially-nulling outer joins for the
output of a LATERAL UNION ALL subquery (Richard Guo)
Avoid name collisions between user-written constraints and
automatically-named NOT NULL constraints (Laurenz Albe)
Fix pg_stat_get_backend_wait_event() and
pg_stat_get_backend_wait_event_type() to report values for auxiliary
processes (Heikki Linnakangas)
Fix casting a composite-type variable to a domain type when returning its
value from a PL/pgSQL function (Tom Lane)
Fix potential null pointer dereference in contrib/hstore's binary input
function (Michael Paquier)
```

That is a release. One WAL replay failure, one encoding complaint, one fix to a
previous fix, a volatility marking, two planner bugs, a constraint naming
collision, a statistics view reporting gap, a PL/pgSQL cast and a null pointer
in `hstore`. Nothing in it is a feature. Read the dates again - 18.3 came two
weeks after 18.2 - and the third item tells you why: "Fix oversight in the fix
for CVE-2026-2007". A release that exists largely to correct the previous one.

## The promise underneath

All of the above assumes something that nobody states when they install a
minor release, and the manual does state it, outside the release notes
entirely.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && grep -n "<sect1 id=\"upgrading\"" runtime.sgml && sed -n "1627,1643p" runtime.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
1615: <sect1 id="upgrading">
This section discusses how to upgrade your database data from one
PostgreSQL release to a newer one.
Current PostgreSQL version numbers consist of a major and a minor version
number. For example, in the version number 10.1, the 10 is the major
version number and the 1 is the minor version number, meaning this would be
the first minor release of the major release 10. For releases before
PostgreSQL version 10.0, version numbers consist of three numbers, for
example, 9.5.3. In those cases, the major version consists of the first two
digit groups of the version number, e.g., 9.5, and the minor version is the
third number, e.g., 3, meaning this would be the third minor release of the
major release 9.5.
```

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "1644,1654p" runtime.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
Minor releases never change the internal storage format and are always
compatible with earlier and later minor releases of the same major version
number. For example, version 10.1 is compatible with version 10.0 and
version 10.6. Similarly, for example, 9.5.3 is compatible with 9.5.0,
9.5.1, and 9.5.6. To update between compatible versions, you simply replace
the executables while the server is down and restart the server. The data
directory remains unchanged -- minor upgrades are that simple.
```

That is the paragraph. Minor releases never change the internal storage format
and are always compatible in both directions. You replace the executables
while the server is down and restart it. The data directory remains unchanged.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "1655,1686p" runtime.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
For major releases of PostgreSQL, the internal data storage format is
subject to change, thus complicating upgrades. The traditional method for
moving data to a new major version is to dump and restore the database,
though this can be slow. A faster method is [pgupgrade]. Replication
methods are also available, as discussed below. (If you are using a
pre-packaged version of PostgreSQL, it may provide scripts to assist with
major version upgrades. Consult the package-level documentation for
details.)
New major versions also typically introduce some user-visible
incompatibilities, so application programming changes might be required.
All user-visible changes are listed in the release notes ([release]); pay
particular attention to the section labeled "Migration". Though you can
upgrade from one major version to another without upgrading to intervening
versions, you should read the major release notes of all intervening
versions.
Cautious users will want to test their client applications on the new
version before switching over fully; therefore, it's often a good idea to
set up concurrent installations of old and new versions. When testing a
PostgreSQL major upgrade, consider the following categories of possible
changes:
```

And the contrast is the rest of the section: for a major release the format is
subject to change, so you dump and restore or run `pg_upgrade`, and you read
every intervening version's notes. Two sentences of policy that decide how much
of your evening an upgrade costs.

## The promise, in two numbers

A paragraph in a manual is a promise. These are the numbers that would have to
move if it were broken.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6 && grep -n "define CATALOG_VERSION_NO" src/include/catalog/catversion.h | expand -t 4 && grep -n "define PG_CONTROL_VERSION" src/include/catalog/pg_control.h | expand -t 4
60:#define CATALOG_VERSION_NO   202506291
25:#define PG_CONTROL_VERSION   1800
```

Two constants in two headers. `PG_CONTROL_VERSION` is the layout of the
control file; `CATALOG_VERSION_NO` is a date-stamped number bumped by any
commit that changes the system catalogues' on-disk definition. A server
refuses to start on a data directory whose numbers do not match its own.

```console runnable
$ psql -tAc "select pg_control_version, catalog_version_no from pg_control_system()"
1800|202506291
```

And the cluster on this node answers with both. 1800 for the control version
and 202506291 for the catalogue - a June 2025 date stamp, three months before
18.0 shipped and fourteen months before 18.6. That is the promise as a fact
rather than a sentence: six minor releases, five hundred and sixty nine
changes, and the catalogue version has not moved since before the branch was
released. Every 18.x binary can open every 18.x data directory because that
number has not changed, and the day it changes is the day the major version
changes with it.

```console runnable
$ printf "executables in the versioned bindir %s\n" "$(ls /usr/lib/postgresql/18/bin | grep -c '')" && ls /usr/lib/postgresql/18/bin | paste -sd" " - | fold -s -w 76 | sed "s/ *$//"
executables in the versioned bindir 38
clusterdb createdb createuser dropdb dropuser initdb oid2name pg_amcheck
pg_archivecleanup pg_basebackup pg_bsd_indent pg_checksums pg_combinebackup
pg_config pg_controldata pg_createsubscriber pg_ctl pg_dump pg_dumpall
pg_isready pg_receivewal pg_recvlogical pg_resetwal pg_restore pg_rewind
pg_test_fsync pg_test_timing pg_upgrade pg_verifybackup pg_waldump
pg_walsummary pgbench pgindent postgres psql reindexdb vacuumdb vacuumlo
```

Thirty eight executables, which is what you would be replacing. That is the
whole of a minor upgrade: stop the server, swap those, start it.

## Who actually ships you the release

Nothing above came from the project directly. The server on this node was
built and shipped by Ubuntu, and that adds a second set of release notes with a
second version number.

```console runnable
$ pg_config --configure | tr "'" "\n" | grep -i "extra-version"
--with-extra-version= (Ubuntu 18.6-0ubuntu0.26.04.1)
```

The parenthesis in every version string on this node is one `configure`
argument, and the previous lesson's build had it empty. This is the packager
writing their own revision into the binary so that a bug report says which
build it came from.

```console runnable
$ dpkg -l | awk '/postgresql/ {printf "%-26s %s\n", $2, $3}' | sed -n "1,8p"
postgresql                 18+290ubuntu1
postgresql-18              18.6-0ubuntu0.26.04.1
postgresql-18-jit          18.6-0ubuntu0.26.04.1
postgresql-client-18       18.6-0ubuntu0.26.04.1
postgresql-client-common   290ubuntu1
postgresql-common          290ubuntu1
postgresql-plperl-18       18.6-0ubuntu0.26.04.1
postgresql-plpython3-18    18.6-0ubuntu0.26.04.1
```

Two version schemes side by side. The per-release packages carry
`18.6-0ubuntu0.26.04.1`, where everything left of the dash is upstream's and
everything right of it is the packager's. The `-common` packages have their own
number entirely, because they are not versioned with the server.

```console runnable
$ ls -l /usr/share/doc/postgresql-18/ | tail -n +2 | awk '{print $1, $9, $10, $11}' | sed "s/ *$//"
-rw-r--r-- NEWS.Debian.gz
lrwxrwxrwx README.Debian.gz -> ../postgresql-common/README.Debian.gz
lrwxrwxrwx changelog.Debian.gz -> ../postgresql-client-18/changelog.Debian.gz
-rw-r--r-- copyright
drwxr-xr-x examples
```

And the packager ships their own changelog, which here is a symlink into the
client package - one file for the whole source package.

```console runnable
$ printf "changelog lines %s  entries %s\n" "$(zcat /usr/share/doc/postgresql-client-18/changelog.Debian.gz | grep -c '')" "$(zcat /usr/share/doc/postgresql-client-18/changelog.Debian.gz | grep -cE '^postgresql')" && zcat /usr/share/doc/postgresql-client-18/changelog.Debian.gz | grep -nE "^postgresql" | expand -t 4
changelog lines 554  entries 10
1:postgresql-18 (18.6-0ubuntu0.26.04.1) resolute-security; urgency=medium
264:postgresql-18 (18.4-0ubuntu0.26.04.1) resolute-security; urgency=medium
376:postgresql-18 (18.3-1) unstable; urgency=medium
428:postgresql-18 (18.2-1) unstable; urgency=medium
491:postgresql-18 (18.1-2) unstable; urgency=medium
497:postgresql-18 (18.1-1) unstable; urgency=medium
526:postgresql-18 (18.0-1) unstable; urgency=medium
533:postgresql-18 (18~rc1-3) unstable; urgency=medium
539:postgresql-18 (18~rc1-2) unstable; urgency=medium
547:postgresql-18 (18~rc1-1) experimental; urgency=medium
```

Five hundred and fifty four lines, ten entries, for six upstream releases. More
entries than releases, and the section after next is about the extra ones.

```console runnable
$ zcat /usr/share/doc/postgresql-client-18/changelog.Debian.gz | sed -n "1,22p" | sed "s/ *$//"
postgresql-18 (18.6-0ubuntu0.26.04.1) resolute-security; urgency=medium

  * New upstream version (LP: #2153489)

    + Note: 18.5 was never released, due to a regression discovered post-wrap.

    + A dump/restore is not required for those running 18.X.

    + However, the first three security entries below describe configuration
      adjustments and data cleanups that you may need to make after updating.

    + Also, if you have any GIN indexes, see the changelog entry below about
      possibly-corrupt reltuples values for their tables.

    + Also, if you use contrib/btree_gist or contrib/ltree, you may need to
      reindex indexes made with those extensions; see the relevant entries
      below.

    + Also, if you are upgrading from a version earlier than 18.2, see those
      release notes as well please.

    + Restrict logical decoding output plugins to the set specified by a new
```

That is the top entry, and the interesting thing about it is that it is not the
packager's own words. The `+` bullets are upstream's Migration section, copied
in.

## The same words twice

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && mkdir -p /home/learner/lab/rn/w && zcat /usr/share/doc/postgresql-client-18/changelog.Debian.gz | sed -n "5,20p" | sed "s/^ *//" | awk '{if ($0 ~ /^[+]/) {if (p != "") print p; sub(/^[+] */,""); p=$0} else if ($0 == "") {if (p != "") print p; p=""} else {p = p " " $0}} END{if (p != "") print p}' | fold -s -w 76 | sed "s/ *$//" > /home/learner/lab/rn/w/pkg.txt && sed -n "26,51p" release-18.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//" > /home/learner/lab/rn/w/up.txt && wc -l /home/learner/lab/rn/w/pkg.txt /home/learner/lab/rn/w/up.txt | sed "s|/home/learner/lab/rn/w/||" | expand -t 8 && diff /home/learner/lab/rn/w/pkg.txt /home/learner/lab/rn/w/up.txt
  10 pkg.txt
   9 up.txt
  19 total
1d0
< Note: 18.5 was never released, due to a regression discovered post-wrap.
9,10c8,9
< Also, if you are upgrading from a version earlier than 18.2, see those
< release notes as well please.
---
> Also, if you are upgrading from a version earlier than 18.2, see
> [release-18-2].
```

Ten lines against nine, and `diff` reduces the whole relationship to two
differences. The packager added the line about 18.5 never having been released,
because a user of the package sees version numbers and deserves to know one is
missing. And the last paragraph differs in exactly the way you would expect:
upstream wrote a cross-reference to another section of the manual, which cannot
survive into a plain text changelog, so the packager rewrote it as a sentence.

Everything else is identical. The migration advice you act on when you take an
Ubuntu update is the migration advice the PostgreSQL project wrote, transcribed.
That is worth knowing in both directions: you can trust the packager's bullets,
and you can read the full entry upstream when the bullet is too short.

```console runnable
$ printf "NEWS lines %s\n" "$(zcat /usr/share/doc/postgresql-18/NEWS.Debian.gz | grep -c '')" && zcat /usr/share/doc/postgresql-18/NEWS.Debian.gz | sed -n "1,12p" | sed "s/ *$//"
NEWS lines 366
postgresql-18 (18.6-0ubuntu0.26.04.1) resolute; urgency=medium

  Note: 18.5 was never released, due to a regression discovered post-wrap.

  A dump/restore is not required for those running 18.X.

  However, the first three security entries below describe configuration
  adjustments and data cleanups that you may need to make after updating.

  Also, if you have any GIN indexes, see the changelog entry below about
  possibly-corrupt reltuples values for their tables.
```

The same text again in a third place. `NEWS.Debian` is the file the package
system shows you when it has something you must read before upgrading, and for
18.6 it holds the migration paragraphs and nothing else.

```console runnable
$ zcat /usr/share/doc/postgresql-client-18/changelog.Debian.gz | sed -n "491,500p" | sed "s/ *$//"
postgresql-18 (18.1-2) unstable; urgency=medium

  * Fix build with LLVM 21.

 -- Christoph Berg <myon@debian.org>  Thu, 11 Dec 2025 17:37:16 +0100

postgresql-18 (18.1-1) unstable; urgency=medium

  * New upstream version 18.1.
```

And here is the extra entry. `18.1-2` has no upstream release behind it at all -
one line, fix build with LLVM 21. A package revision with the same upstream
version and a different packaging number is a rebuild, and nothing in the
server changed. Ten changelog entries for six upstream releases, and this is
where two of the extra four come from. When you are chasing a behaviour change
between two installed versions, the first thing to check is whether the
difference is upstream's at all.

## The two sections a minor release has not got

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && sed -n "8750,8812p" release-18.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
PostgreSQL 18 contains many new features and enhancements, including:
An asynchronous I/O (AIO) subsystem that can improve performance of
sequential scans, bitmap heap scans, vacuums, and other operations.
pg_upgrade now retains optimizer statistics.
Support for "skip scan" lookups that allow using multicolumn B-tree indexes
in more cases.
uuidv7() function for generating timestamp-ordered UUIDs.
Virtual generated columns that compute their values during read operations.
This is now the default for generated columns.
OAuth authentication support.
OLD and NEW support for RETURNING clauses in [sql-insert], [sql-update],
[sql-delete], and [sql-merge] commands.
```

That is 18.0's highlights, and no minor release has one. Six bullet points for
two hundred and eighteen items, which is the other reading skill: a major
release gives you a summary written by someone who chose what mattered.
Asynchronous I/O, retained statistics across `pg_upgrade`, skip scan, `uuidv7`,
virtual generated columns and OAuth.

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && printf "acknowledged names %s\n" "$(sed -n '12998,13518p' release-18.sgml | grep -c '<member>')" && sed -n "12998,13518p" release-18.sgml | grep "<member>" | sed "s/<[^>]*>//g" | sed "s/^ *//" | iconv -f UTF-8 -t ASCII//TRANSLIT | sed -n "1,3p" && sed -n "12998,13518p" release-18.sgml | grep "<member>" | sed "s/<[^>]*>//g" | sed "s/^ *//" | iconv -f UTF-8 -t ASCII//TRANSLIT | tail -2
acknowledged names 507
Abhishek Chanda
Adam Guo
Adam Rauch
Zhijie Hou
Zsolt Parragi
```

And five hundred and seven names in the acknowledgements, which is also only in
the major release. Thirty people are named beside items; five hundred and seven
are named for the release. The gap between those two numbers is review,
testing, reporting and discussion.

## What the notes do not contain

```console runnable
$ cd /home/learner/lab/rn/postgresql-18.6/doc/src/sgml && printf "items %s  REL_18_STABLE commits named %s  rendered links %s  items with a code example %s\n" "$(grep -c '<listitem>' release-18.sgml)" "$(grep -c '^Branch: REL_18_STABLE' release-18.sgml)" "$(grep -c '&sect;' release-18.sgml)" "$(grep -c '<programlisting>' release-18.sgml)"
items 569  REL_18_STABLE commits named 438  rendered links 760  items with a code example 4
```

Five hundred and sixty nine items. Four hundred and thirty eight of them name
a commit on this branch. Seven hundred and sixty rendered links. Four code
examples in thirteen and a half thousand lines.

Hold that last number against the first paragraph of the appendix. The notes
are deliberately not a complete list, they are deliberately not a tutorial, and
four code examples in a year means an entry includes code only when you cannot
act on the entry without it - the `output_plugin_libraries` line to add, the
query to find corrupt `reltuples`. Everything else is prose with a link to the
commit, and that is the document working as designed: short enough to read all
of, with a route to the full truth for every line.

## The other two engines

```console runnable
$ mysql --version && printf "changelog lines %s  entries %s\n" "$(zcat /usr/share/doc/mysql-server/changelog.Debian.gz | grep -c '')" "$(zcat /usr/share/doc/mysql-server/changelog.Debian.gz | grep -cE '^mysql')" && zcat /usr/share/doc/mysql-server/changelog.Debian.gz | sed -n "1,14p" | sed "s/ *$//"
mysql  Ver 8.4.11-0ubuntu0.26.04.1 for Linux on aarch64 ((Ubuntu))
changelog lines 386  entries 27
mysql-8.4 (8.4.11-0ubuntu0.26.04.1) resolute-security; urgency=medium

  * SECURITY UPDATE: Update to 8.4.11 to fix security issues
    - CVE-2026-46936, CVE-2026-47012, CVE-2026-47023, CVE-2026-47052,
      CVE-2026-47064, CVE-2026-60145, CVE-2026-60163, CVE-2026-60177,
      CVE-2026-60178, CVE-2026-60182, CVE-2026-60183, CVE-2026-60184,
      CVE-2026-60185, CVE-2026-60186, CVE-2026-60187, CVE-2026-60188,
      CVE-2026-60189, CVE-2026-60190, CVE-2026-60191, CVE-2026-60315,
      CVE-2026-60316, CVE-2026-60331, CVE-2026-60332, CVE-2026-60585,
      CVE-2026-60747, CVE-2026-61081, CVE-2026-61094, CVE-2026-61096,
      CVE-2026-61109

 -- Marc Deslauriers <marc.deslauriers@ubuntu.com>  Wed, 26 Aug 2026 08:40:36 -0400
```

MySQL's package carries twenty seven changelog entries, and the top one is the
whole answer. A security update to 8.4.11, and a list of twenty nine CVE
identifiers. No description of any of them, no migration advice, no names.

```console runnable
$ printf "mysql doc files %s  anything named release %s  CVE lines %s\n" "$(ls /usr/share/doc/mysql-server /usr/share/doc/mysql-client /usr/share/doc/mysql-common | grep -c '')" "$(find /usr/share/doc -iname "*release*" 2> /dev/null | grep -ci mysql)" "$(zcat /usr/share/doc/mysql-server/changelog.Debian.gz | grep -c CVE-)"
mysql doc files 17  anything named release 0  CVE lines 69
```

And there is nothing else in the package. Seventeen documentation files, none
of them a release note. Upstream's release notes for MySQL exist and are good,
and they are on a website - they are not in the source tree and not in the
package. An operator on this node who wants to know what 8.4.11 changed has
twenty nine CVE numbers and a browser.

```console runnable
$ sqlite3 --version && sqlite3 :memory: "select sqlite_version(), sqlite_source_id()" && printf "changelog lines %s  entries %s  distribution patches %s\n" "$(zcat /usr/share/doc/sqlite3/changelog.Debian.gz | grep -c '')" "$(zcat /usr/share/doc/sqlite3/changelog.Debian.gz | grep -cE '^sqlite3')" "$(zcat /usr/share/doc/sqlite3/changelog.Debian.gz | grep -c 'debian/patches')"
3.46.1 2024-08-13 09:16:08 c9c2ab54ba1f5f46360f1b4f35d849cd3f080e6fc2b6c60e91b16c63f69aalt1 (64-bit)
3.46.1|2024-08-13 09:16:08 c9c2ab54ba1f5f46360f1b4f35d849cd3f080e6fc2b6c60e91b16c63f69aalt1
changelog lines 203  entries 24  distribution patches 4
```

SQLite is the other extreme and the most interesting of the three. The library
reports its own source check-in date: August 2024. The package version says
`3.46.1-9ubuntu0.3`.

```console runnable
$ zcat /usr/share/doc/sqlite3/changelog.Debian.gz | sed -n "1,10p" | sed "s/ *$//"
sqlite3 (3.46.1-9ubuntu0.3) resolute-security; urgency=medium

  * SECURITY UPDATE: buffer overflow via integer truncation in sqlar extension
    - debian/patches/CVE-2026-39113.patch: change sqlite3_value_int() to
      sqlite3_value_int64() in sqlarUncompressFunc() in ext/misc/sqlar.c to
      prevent 32-bit truncation of the decompressed size, which caused an
      undersized buffer allocation and heap buffer overflow via uncompress().
    - CVE-2026-39113

 -- Leonidas Da Silva Barbosa <leo.barbosa@canonical.com>  Thu, 03 Sep 2026 11:45:25 -0300
```

And the changelog says what that means. The distribution did not take a newer
upstream release to fix the bug; it patched the 2024 release, and the patch file
is named in the entry. Four entries in that changelog reference
`debian/patches`. So the version you query the library for and the version you
are actually running are two different things, and only the changelog can tell
you - which is the same lesson as the Ubuntu parenthesis in our own version
string, taken to its conclusion.

## Clearing up

```console runnable
$ rm -rf /home/learner/lab/rn && ls /home/learner/lab && printf "course cluster processes %s\n" "$(pgrep -x postgres | grep -c '')"
rn-src
course cluster processes 9
```

The tarball cache stays for the next lesson, and the course cluster's nine
processes were never touched - nothing in this lesson started a server.

```quiz
id: q-rn-missing-version
question: The releases in `release-18.sgml` are numbered 18.0, 18.1, 18.2, 18.3, 18.4 and 18.6. What is the right conclusion about 18.5?
options:
  - text: It was wrapped and then withdrawn, and the manual says so in the 18.6 notes
    correct: true
    explain: The line is in the file - 18.5 was never released, due to a regression discovered post-wrap. A version number is stamped into the source when the release is wrapped, so a release pulled after wrapping has already consumed its number and the next release takes the one after. The project writes the gap down rather than leaving you to wonder, and so does the packager, who prepended the same sentence to the Ubuntu changelog entry.
  - text: It is in the file but under a different id, since the six `sect1` ids do not all match their versions
    why: The six ids read `release-18-6`, `release-18-4`, `release-18-3`, `release-18-2`, `release-18-1` and `release-18`. There is no seventh section and no `release-18-5` anywhere in the file.
  - text: The notes for it are on the website with the prior releases, because withdrawn releases are moved there
    why: The `release-prior` section points at the website for earlier major branches, not for withdrawn minor releases. There are no 18.5 notes anywhere, because there was no 18.5.
  - text: The numbering skips a version whenever a release is security-only
    why: Nothing in the file supports that. 18.6 is itself the release with thirty two CVE mentions and it was numbered in sequence.
```

```quiz
id: q-rn-migration-chain
question: A cluster running 18.1 is about to be upgraded to 18.6. The 18.6 Migration section is read. Why is that not enough?
options:
  - text: Because 18.3, 18.4 and 18.6 all carry a forward reference to 18.2, whose own Migration section asks for `ltree` indexes to be reindexed
    correct: true
    explain: The Migration sections chain backwards. 18.6's says "if you are upgrading from a version earlier than 18.2, see those release notes", and so do 18.3's and 18.4's. 18.2's own section is the one that asks for the reindex. A cluster that skips releases has to read every intervening Migration section, not just the newest one, and the notes are written on the assumption that you will.
  - text: Because the Migration section only covers the storage format, and behaviour changes are elsewhere
    why: It is the other way round. The storage format is guaranteed not to change in a minor release; the Migration section exists precisely for the behaviour changes and the data cleanups.
  - text: Because 18.5 is missing, so the chain of notes is broken and the 18.4 section has to be read instead
    why: 18.5 was never released, so there is nothing missing from the chain. 18.4's section does have to be read, but for the reason in the correct answer - it carries the same reference to 18.2.
  - text: Because a jump of five releases needs `pg_upgrade` rather than a binary swap
    why: 18.1 and 18.6 are the same major version. The manual's own paragraph says you replace the executables while the server is down and the data directory remains unchanged, however many minor releases you skip.
```

```quiz
id: q-rn-comment
question: One 18.6 entry is sixty five lines in the source. Twenty of them are an SGML comment holding two `Author` lines and fourteen `Branch` lines. What does the comment buy a reader that the rendered entry does not?
options:
  - text: The scope of the fix, since the branch list names every stable branch the commit was applied to and the timestamps show it was co-ordinated
    correct: true
    explain: The rendered entry links two commits - this branch's and the one beside it. The comment lists all fourteen, seven per author, across `master`, 19, 18, 17, 16, 15 and 14, all within a minute of each other on one morning. A fix back-patched to six stable branches in one sitting is a security fix, and the comment is where that is visible. A reader of the website never sees any of it.
  - text: The text of the commit messages, which is why the comment is so much longer than the entry
    why: The comment holds names, branches, hashes and timestamps. The commit messages are on the other side of the links, at the project's commit redirector.
  - text: The CVE number, which is kept out of the rendered entry until the embargo lifts
    why: The CVE is in the rendered entry, in its last line, and so is the acknowledgement of the reporter. Nothing is embargoed in a published release note.
  - text: Nothing operational - it is bookkeeping for the committer and is stripped from the tarball
    why: It is in the tarball, which is where this lesson read it, and the branch list is as operational as anything in the file.
```

```quiz
id: q-rn-catversion
question: On the 18.6 server, `pg_control_system()` answers `1800` and `202506291`, a June 2025 date stamp from three months before 18.0 shipped. What does the second number establish?
options:
  - text: That no change in six minor releases altered the on-disk definition of the system catalogues, which is the manual's compatibility promise as a fact
    correct: true
    explain: The `CATALOG_VERSION_NO` constant is bumped by any commit that changes the catalogues' on-disk definition, and a server refuses to start on a data directory whose number does not match its own. It has not moved across five hundred and sixty nine changes in 18.0 through 18.6. That is why every 18.x binary opens every 18.x data directory, and the day it moves is the day the major version moves with it.
  - text: That the data directory on this node was created in June 2025
    why: It is a constant compiled into the binary from `catversion.h`, not a timestamp of anything on this machine. `initdb` copies it into the control file so the two can be compared.
  - text: That the catalogues have not changed at all since June 2025, including their contents
    why: Their contents changed - 18.6 added a server parameter, among much else. The number tracks the on-disk definition, which is the layout the files are written in, not the rows in them.
  - text: That the number is only checked by `pg_upgrade`, so it says nothing about a minor release
    why: It is checked by the server at startup, every time. That is exactly what makes it a guarantee rather than a convention.
```

```quiz
id: q-rn-new-guc
question: 18.6 is a minor release, and its first item adds a new server parameter, `output_plugin_libraries`. How does that sit with the rule that a minor release changes nothing?
options:
  - text: The rule is about the on-disk format, and a new parameter is a new name in a view rather than a new byte in the data directory
    correct: true
    explain: The manual's promise is specific - minor releases never change the internal storage format and are always compatible in both directions. A new GUC adds a row to `pg_settings` and leaves the data directory alone, so `CATALOG_VERSION_NO` does not move. It can still break you, which is why the item is first and why `pg_upgrade --check` was taught to fail when the new cluster's setting does not permit the plugins the old cluster's slots use.
  - text: It does not sit with it, and the parameter is why 18.5 was withdrawn
    why: 18.5 was withdrawn for a regression found after wrapping, and the notes say nothing more about it. The parameter arrived in 18.6 as the first item of its Changes section.
  - text: The parameter is only read at build time, so no running server is affected
    why: The `pg_settings` view reports it with the context `superuser` on the running server, and the entry describes adding plugins to it after updating. It is a runtime setting.
  - text: New parameters are allowed in a minor release only when they default to off
    why: It does not default to off. It defaults to `pgoutput, test_decoding`, which is the set of plugins the project ships, and that default is what breaks an installation using a third-party plugin.
```

```quiz
id: q-rn-grep-feature
question: Nine greps over `release-18.sgml` gave `logical replication` 16, `partition` 52, `GIN` 57, `pgcrypto` 19, `btree_gist` 7, `ltree` 11. What is that list for?
options:
  - text: Turning "what changed" into "what changed in the part I use", which is the only version of the question an operator can act on
    correct: true
    explain: Five hundred and sixty nine items is too many to read and the wrong thing to read. A count per feature tells you where to spend the reading - sixteen paragraphs if your system is built on logical replication, nought if it does not use `ltree`. The two advisories in 18.6's Migration section are both reachable this way, from `GIN` to the `reltuples` entry and from `btree_gist` to the `NaN` entry.
  - text: Measuring which subsystems are least stable, so that the ones with high counts can be avoided
    why: A high count means a subsystem that is heavily used and actively worked on. `GIN` at fifty seven and `partition` at fifty two are two of the most used features in the server.
  - text: Finding the items that apply to your major version, since the counts differ per branch
    why: Every item in this file applies to version 18 - that is what one file per branch means. The counts are per feature, not per branch.
  - text: Checking that the notes are complete, by comparing each count with the git log
    why: The appendix says in its first paragraph that the notes are deliberately not complete. A grep over them cannot establish completeness and is not trying to.
```

```quiz
id: q-rn-reltuples
question: The 18.6 entry about parallel GIN index builds says a bogus `reltuples` value could leave autovacuum never deciding the table needs processing, and that the situation will not self-heal. Why does the Migration section tell you to go and look?
options:
  - text: Because installing the fix stops new bad values being written and does nothing about the ones already in `pg_class`
    correct: true
    explain: The bug wrote a nonsense row count, possibly `Infinity` or `NaN`. The new binary cannot repair a number another binary already stored, so a table affected before the upgrade stays unprocessed by autovacuum afterwards. That is why the entry hands you a query over tables with GIN indexes and tells you that a manual `ANALYZE`, or creating another index, resets the value.
  - text: Because the fix requires a reindex of every GIN index before the server will start
    why: Nothing requires a reindex here. The index is fine; it is the row count in `pg_class` that is wrong. The reindex advisory in the same section belongs to `btree_gist` and `ltree`.
  - text: Because the bad value is in the index itself and only a rebuild can read it back out
    why: The value is in `pg_class.reltuples`, which is a catalogue row, and the entry's own query reads it with a plain `SELECT`.
  - text: Because autovacuum would fix it on its next pass, which may be weeks away
    why: The entry says the opposite in as many words - the situation will not self-heal. A table autovacuum has decided not to process is a table it will keep not processing.
```

```quiz
id: q-rn-packager-diff
question: The Ubuntu changelog's top entry and the upstream 18.6 Migration section were folded the same way and compared. `diff` reported two differences in ten lines. What were they?
options:
  - text: A line the packager added about 18.5 never having been released, and a cross-reference that upstream wrote as a link and the packager rewrote as a sentence
    correct: true
    explain: Everything else is identical, which is the finding. The migration advice you act on when you take an Ubuntu update is upstream's advice transcribed, so the packager's bullets can be trusted and the full entry can be read upstream when a bullet is too short. The two differences are both honest - a user of the package sees version numbers and deserves to be told one is missing, and a `linkend` into another section of the manual cannot survive into a plain text file.
  - text: The packager dropped the GIN advisory, since Ubuntu builds without GIN support
    why: The GIN paragraph is in both, word for word. Nothing in the server is built without GIN.
  - text: The packager rewrote the advice in their own words throughout, which is why only two lines matched
    why: The `diff` output reported two differences, not two matches. Eight of the ten lines are byte identical.
  - text: Upstream's text mentions CVE numbers that the packager replaced with Launchpad bug numbers
    why: The entry carries one Launchpad number, on the `New upstream version` line above the bullets, which is outside the compared range. The migration paragraphs mention no CVE numbers at all.
```

```quiz
id: q-rn-packaging-revision
question: Ten changelog entries cover six upstream releases. One of them, `18.1-2`, says only "Fix build with LLVM 21". What is it?
options:
  - text: A rebuild of the same upstream release with a different packaging revision, in which nothing in the server changed
    correct: true
    explain: The version is `18.1-2` against `18.1-1`. Everything left of the dash is upstream's and everything right of it is the packager's, so a bumped suffix with an unchanged prefix is the packaging changing and the source not. It is the first thing to check when chasing a behaviour difference between two installed versions, because the difference may not be upstream's at all - and it is where two of the four extra changelog entries come from.
  - text: An 18.1 security release that upstream published without a release note
    why: Every upstream release has a note in `release-18.sgml`, and there are six of them. An entry with no upstream release behind it is a packaging revision.
  - text: The entry for 18.5, filed under 18.1 because 18.5 was withdrawn
    why: 18.5 has no entry anywhere. This one is dated December 2025, between 18.1 and 18.2.
  - text: A backport of an LLVM fix from a later upstream release into 18.1
    why: The one line is about building the package, not about the server's behaviour. The JIT support is compiled against whichever LLVM the distribution ships, and a new major LLVM can break the build without changing anything the server does.
```

## What to remember

- The release notes are one file per branch, `doc/src/sgml/release-18.sgml`, in
  the tarball. Older branches' notes are not in the tree at all - they are on
  the website.
- The appendix states the terms in four paragraphs. The notes are deliberately
  not complete, the complete list is the git log, the name beside an item is
  the major developer rather than the sole author, and there might be
  additional commits which are not shown.
- Each minor release has exactly two sections, Migration and Changes. Migration
  is the one you read before upgrading, and most of the time it is one line
  saying a dump and restore is not required.
- Migration sections chain backwards. 18.3, 18.4 and 18.6 all say "if you are
  upgrading from a version earlier than 18.2, see those release notes". A
  cluster that skipped releases reads every intervening Migration section.
- A version number can be missing. 18.5 was wrapped and withdrawn, and the
  notes say so in one line rather than leaving a gap.
- An item's source is longer than its rendering. A twenty line comment above
  each entry holds the author lines and one `Branch` line per branch, each with
  the commit hash and timestamp. A fix back-patched to six stable branches
  within one minute is a security fix, and only the comment shows that.
- The seven hundred and sixty section markers in the rendered notes are
  `<ulink url="&commit_baseurl;HASH">`, with the base declared once in
  `postgres.sgml` as `https://postgr.es/c/`. Every link is a one-click route
  from a sentence to the commit behind it.
- Read the notes by feature, not front to back. One grep per subsystem turns
  five hundred and sixty nine items into the dozen paragraphs that concern you.
- Minor releases never change the internal storage format - the manual says so
  in `runtime.sgml`, and `CATALOG_VERSION_NO` not having moved since June 2025
  across six releases is the same statement as a number the server will tell
  you. A minor upgrade is stopping the server, swapping thirty eight
  executables, and starting it.
- A new server parameter in a minor release does not break that promise. It
  adds a row to `pg_settings` and no bytes to the data directory. It can still
  break your replication, which is why 18.6 put it first.
- A fix for corrupt data stops the corruption and does not repair what is
  already stored. That is why a Migration section tells you to go and look, and
  why the entry hands you the query.
- The packager is a second publisher with a second version number. Everything
  left of the dash in `18.6-0ubuntu0.26.04.1` is upstream's, everything right
  of it is theirs, and a bumped suffix with an unchanged prefix is a rebuild in
  which nothing in the server changed.
- The Ubuntu changelog's migration bullets are upstream's Migration section
  transcribed, differing in two lines out of ten. Trust them, and read the full
  entry upstream when a bullet is too short.
- Highlights and acknowledgements exist only in a major release. Thirty people
  are named beside items in a year of this branch; five hundred and seven are
  acknowledged for 18.0.

## Practical tasks

```task
id: p-rn-the-notes-in-the-tree
title: "The notes in the tree"
folder: /home/learner/lab/rn-t1
timeout: 300
setup: |
  set -e
  S=/home/learner/lab/rn-src
  W=/home/learner/lab/rn-t1
  mkdir -p $S
  if [ ! -s $S/postgresql-18.6.tar.gz ]; then
    cd $S && curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz
  fi
  rm -rf $W; mkdir -p $W; cd $W
  tar xf $S/postgresql-18.6.tar.gz
goal: |
  A source tree straight out of the tarball is unpacked in this folder, at
  `postgresql-18.6`. The release notes are two files under `doc/src/sgml`, and this task is
  the two of them read as source. The course cluster is running beside you and nothing here
  needs it.
  
  Write four files in this folder.
  
  In `notes.txt`: which `release*.sgml` files there are and their line counts; then the lines
  of `filelist.sgml` that declare them and the line of `postgres.sgml` that pulls the
  appendix in; then the eleven line comment in `release.sgml` that explains why there is one
  file per branch, and the `release-prior` paragraph that follows it with its markup
  stripped.
  
  In `terms.txt`: the four paragraphs of `release.sgml` that set the terms for the whole
  document - what the notes contain, where the complete list is, what the name beside an item
  means, and what a section marker is - each with its markup stripped and folded, separated
  by a `---` line.
  
  In `releases.txt`: every `release-18*` section with the line it starts on and its date,
  newest first; then the gap between each pair of consecutive releases; then the opening
  paragraphs of 18.6, which is where the missing version number is explained; then every
  `sect2` with its line, and how many items each release holds.
  
  In `migration.txt`: the whole Migration section of 18.6 with its markup stripped, and how
  many paragraphs it is and how many of those are advisories; then the Migration sections of
  18.4, 18.3, 18.2 and 18.1 in that order, each separated by a `---` line, which read
  together are the upgrade rule for this branch.
hints:
  - '`wc -l release*.sgml` for the counts. The comment in `release.sgml` is at lines 63 to 73 and the `release-prior` paragraph at 75 to 82; the four paragraphs of terms are at 28, 38, 48 and 54, each running eight lines or fewer.'
  - 'To strip markup and fold a range into readable prose, join the lines first and split on the closing `</para>` tag - the tags span lines, so stripping before joining leaves fragments.'
  - 'Rewrite `<xref linkend="x"/>` as `[x]` before you strip, or it becomes a bare full stop, and turn `&sect;` into `S` and `&mdash;` into `--` since this course is ASCII.'
  - 'Keep each pipeline the same so your files reproduce. Fold with `fold -s -w 76` and strip the trailing space `fold -s` leaves with `sed "s/ *$//"`.'
  - 'An `awk` that remembers the current `<sect1 id=` and counts `<listitem>` gives the items per release. The dates are the first `<para>` of each section.'
  - 'The Migration sections start at 23 (18.6), 3618 (18.4), 5489 (18.3), 5768 (18.2) and 7565 (18.1); an advisory paragraph begins `However,` or `Also,`.'
solution: |
  cd /home/learner/lab/rn-t1
  W=/home/learner/lab/rn-t1
  T=$W/postgresql-18.6
  D=$T/doc/src/sgml
  R=release-18.sgml
  PB='s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g'
  XR='s|<xref +linkend="([^"]+)"[^>]*>|[\1]|g'
  ST='s/<[^>]*>//g'
  EN='s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g'
  TR='s/ *$//'
  cd $D
  
  echo "=== where the notes live" > $W/notes.txt
  ls -1 release*.sgml >> $W/notes.txt
  wc -l release*.sgml | expand -t 8 >> $W/notes.txt
  grep -n release filelist.sgml >> $W/notes.txt
  grep -n '&release;' postgres.sgml >> $W/notes.txt
  echo "--- one file per branch" >> $W/notes.txt
  sed -n "63,73p" release.sgml | expand -t 8 >> $W/notes.txt
  sed -n "75,82p" release.sgml | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/notes.txt
  
  echo "=== what the appendix says the notes are" > $W/terms.txt
  for RG in 28,36 38,46 48,52 54,61; do
    sed -n "${RG}p" release.sgml | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/terms.txt
    echo "---" >> $W/terms.txt
  done
  
  echo "=== the six releases" > $W/releases.txt
  awk '/<sect1 id="release-18/{ln=NR; id=$0; sub(/.*id="/,"",id); sub(/">.*/,"",id); f=1} f && /<para>2[0-9][0-9][0-9]-[0-9][0-9]-/{d=$0; gsub(/[^0-9-]/,"",d); printf "%-6s %-16s %s\n", ln, id, d; f=0}' $R >> $W/releases.txt
  echo "--- the gaps between them" >> $W/releases.txt
  awk '/<para>2[0-9][0-9][0-9]-[0-9][0-9]-/{d=$0; gsub(/[^0-9-]/,"",d); n++; v[n]=d} END{for (i=n; i>1; i--) printf "%s to %s\n", v[i], v[i-1]}' $R >> $W/releases.txt
  echo "--- the one that is missing" >> $W/releases.txt
  sed -n "12,22p" $R | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/releases.txt
  echo "--- the shape of a release" >> $W/releases.txt
  grep -n "<sect2 id=" $R | expand -t 4 >> $W/releases.txt
  awk '/<sect1 id="release-18/{s=$0; sub(/.*id="/,"",s); sub(/">.*/,"",s)} /<listitem>/{c[s]++} END{for (k in c) printf "%-16s %s items\n", k, c[k]}' $R | sort >> $W/releases.txt
  
  echo "=== migration to 18.6" > $W/migration.txt
  sed -n "23,51p" $R | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/migration.txt
  printf "paragraphs %s  of which advisories %s\n" "$(sed -n '23,51p' $R | grep -c '<para>')" "$(sed -n '23,51p' $R | grep -c '^    However,\|^    Also,')" >> $W/migration.txt
  echo "--- and the chain backwards" >> $W/migration.txt
  for RG in 3618,3630 5489,5501 5768,5781 7565,7572; do
    sed -n "${RG}p" $R | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/migration.txt
    echo "---" >> $W/migration.txt
  done
  cd $W
  ls *.txt | paste -sd" " -
checks:
  - name: "where the notes live"
    run: cd /home/learner/lab/rn-t1 && test -s notes.txt && cat notes.txt
    expect: |
      === where the notes live
      release-18.sgml
      release.sgml
       13518 release-18.sgml
          84 release.sgml
       13602 total
      182:<!ENTITY release    SYSTEM "release.sgml">
      183:<!ENTITY release-18 SYSTEM "release-18.sgml">
      278:  &release;
      --- one file per branch
      <!--
        When beginning a new major-release series, create a new release-NN.sgml
        file, removing the previous one, and change the &-reference here.
        Don't forget to update filelist.sgml.
      
        The reason for keeping each branch's release notes in a differently-named
        file is to reduce confusion when preparing minor-release updates.
        All the active branches have to be edited concurrently when doing that.
      -->
      
      &release-18;
      Prior Releases
      Release notes for prior release branches can be found at
      https://www.postgresql.org/docs/release/
  - name: "what the appendix says they are"
    run: cd /home/learner/lab/rn-t1 && test -s terms.txt && cat terms.txt
    expect: |
      === what the appendix says the notes are
      The release notes contain the significant changes in each PostgreSQL
      release, with major features and migration issues listed at the top. The
      release notes do not contain changes that affect only a few users or
      changes that are internal and therefore not user-visible. For example, the
      optimizer is improved in almost every release, but the improvements are
      usually observed by users as simply faster queries.
      ---
      A complete list of changes for each release can be obtained by viewing the
      Git logs for each release. The pgsql-committers email list records all
      source code changes as well. There is also a web interface that shows
      changes to specific files.
      ---
      The name appearing next to each item represents the major developer for
      that item. Of course all changes involve community discussion and patch
      review, so each item is truly a community effort.
      ---
      Section markers (S) in the release notes link to gitweb pages which show
      the primary git commit messages and source tree changes responsible for the
      release note item. There might be additional git commits which are not
      shown.
      ---
  - name: "the six releases"
    run: cd /home/learner/lab/rn-t1 && test -s releases.txt && cat releases.txt
    expect: |
      === the six releases
      4      release-18-6     2026-08-13
      3604   release-18-4     2026-05-14
      5475   release-18-3     2026-02-26
      5754   release-18-2     2026-02-12
      7551   release-18-1     2025-11-13
      8740   release-18       2025-09-25
      --- the gaps between them
      2025-09-25 to 2025-11-13
      2025-11-13 to 2026-02-12
      2026-02-12 to 2026-02-26
      2026-02-26 to 2026-05-14
      2026-05-14 to 2026-08-13
      --- the one that is missing
      This release contains a variety of fixes from 18.4. For information about
      new features in major release 18, see [release-18].
      Note: 18.5 was never released, due to a regression discovered post-wrap.
      --- the shape of a release
      23:  <sect2 id="release-18-6-migration">
      53:  <sect2 id="release-18-6-changes">
      3618:  <sect2 id="release-18-4-migration">
      3631:  <sect2 id="release-18-4-changes">
      5489:  <sect2 id="release-18-3-migration">
      5502:  <sect2 id="release-18-3-changes">
      5768:  <sect2 id="release-18-2-migration">
      5782:  <sect2 id="release-18-2-changes">
      7565:  <sect2 id="release-18-1-migration">
      7573:  <sect2 id="release-18-1-changes">
      8748:  <sect2 id="release-18-highlights">
      9091:  <sect2 id="release-18-changes">
      12998:  <sect2 id="release-18-acknowledgements">
      release-18       218 items
      release-18-1     53 items
      release-18-2     75 items
      release-18-3     9 items
      release-18-4     74 items
      release-18-6     140 items
  - name: "migration, and the chain backwards"
    run: cd /home/learner/lab/rn-t1 && test -s migration.txt && cat migration.txt
    expect: |
      === migration to 18.6
      Migration to Version 18.6
      A dump/restore is not required for those running 18.X.
      However, the first three security entries below describe configuration
      adjustments and data cleanups that you may need to make after updating.
      Also, if you have any GIN indexes, see the changelog entry below about
      possibly-corrupt reltuples values for their tables.
      Also, if you use contrib/btree_gist or contrib/ltree, you may need to
      reindex indexes made with those extensions; see the relevant entries below.
      Also, if you are upgrading from a version earlier than 18.2, see
      [release-18-2].
      paragraphs 5  of which advisories 4
      --- and the chain backwards
      Migration to Version 18.4
      A dump/restore is not required for those running 18.X.
      However, if you are upgrading from a version earlier than 18.2, see
      [release-18-2].
      ---
      Migration to Version 18.3
      A dump/restore is not required for those running 18.X.
      However, if you are upgrading from a version earlier than 18.2, see
      [release-18-2].
      ---
      Migration to Version 18.2
      A dump/restore is not required for those running 18.X.
      However, if you have any indexes on ltree columns, it may be necessary to
      reindex them after updating. See the sixth changelog entry below.
      ---
      Migration to Version 18.1
      A dump/restore is not required for those running 18.X.
      ---
```

```task
id: p-rn-one-entry-and-the-census
title: "One entry, and the census"
folder: /home/learner/lab/rn-t2
timeout: 300
setup: |
  set -e
  S=/home/learner/lab/rn-src
  W=/home/learner/lab/rn-t2
  mkdir -p $S
  if [ ! -s $S/postgresql-18.6.tar.gz ]; then
    cd $S && curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz
  fi
  rm -rf $W; mkdir -p $W; cd $W
  tar xf $S/postgresql-18.6.tar.gz
goal: |
  The same tree is unpacked in this folder. This task is one entry read from the inside,
  and then the whole file counted. The course cluster is running and one of the files below
  asks it a question.
  
  Write four files in this folder.
  
  In `item.txt`: the twenty line comment above the `pgcrypto` entry of 18.6, raw; then the
  entry itself with its markup stripped and folded; then one line giving the entry's total
  lines, its comment lines, its rendered paragraphs, its author lines, its branch lines and
  its commit links.
  
  In `links.txt`: how many section markers the file holds, how many uses of
  `commit_baseurl`, and which files use it; then the first four `commit_baseurl` lines with
  their line numbers, and the line of `postgres.sgml` that declares the entity; then the
  first item of 18.6 with its markup stripped, and the name, setting and context the running
  server reports for the parameter that item introduced.
  
  In `census.txt`: the author lines and the number of distinct authors, and the twelve
  most frequent names with their counts; then every branch with its count, and one line
  giving the branch lines, the distinct commit hashes and how many branch lines name a
  release tag, followed by the oldest and newest commit dates in the file; then the CVE
  mentions and the distinct CVEs and the items thanking a reporter, the CVE count per
  release, and one line giving the items, the rendered links and the items with a code
  example.
  
  In `features.txt`: a count per feature for nine features, which is how you decide what to
  read; then the lines mentioning `reltuples`, and the two entries that the 18.6 Migration
  section's advisories point at, with their markup stripped.
hints:
  - 'The entry is lines 118 to 182 of `release-18.sgml`, with the comment at 118 to 137 and the rendering at 138 to 182. The first item of 18.6 is at 75 to 116.'
  - 'Use the same strip-and-fold pipeline as the first task so the two files agree.'
  - 'A `grep -c` for the section-marker entity counts them, and `grep -l commit_baseurl *.sgml` says which files use it.'
  - 'For the author histogram, cut the name off at the opening angle bracket of the address and pass it through `iconv -f UTF-8 -t ASCII//TRANSLIT`, since one of the names is not ASCII.'
  - 'A `Branch` line is `Branch: NAME [hash] date time zone`, except that seventy three of them carry a `Release:` field before the hash - so take the first field that looks like a date rather than the fourth field.'
  - 'The two entries the advisories point at are at 1085 and 3218. `grep -ci` for each feature, and quote the one feature name that has a space in it.'
solution: |
  cd /home/learner/lab/rn-t2
  W=/home/learner/lab/rn-t2
  T=$W/postgresql-18.6
  D=$T/doc/src/sgml
  R=release-18.sgml
  PB='s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g'
  XR='s|<xref +linkend="([^"]+)"[^>]*>|[\1]|g'
  ST='s/<[^>]*>//g'
  EN='s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g'
  TR='s/ *$//'
  cd $D
  
  echo "=== one entry, the comment first" > $W/item.txt
  sed -n "118,137p" $R >> $W/item.txt
  echo "--- and the same entry rendered" >> $W/item.txt
  sed -n "138,182p" $R | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/item.txt
  printf "lines %s  comment %s  rendered paragraphs %s  authors %s  branch lines %s  commit links %s\n" "$(sed -n '118,182p' $R | grep -c '')" "$(sed -n '118,137p' $R | grep -c '')" "$(sed -n '138,182p' $R | grep -c '<para>')" "$(sed -n '118,137p' $R | grep -c '^Author:')" "$(sed -n '118,137p' $R | grep -c '^Branch:')" "$(sed -n '138,182p' $R | grep -c 'commit_baseurl')" >> $W/item.txt
  
  echo "=== the links back to the commits" > $W/links.txt
  printf "section markers %s  commit_baseurl uses %s  declared in %s\n" "$(grep -c '&sect;' $R)" "$(grep -c commit_baseurl $R)" "$(grep -l commit_baseurl *.sgml | paste -sd' ' -)" >> $W/links.txt
  grep -n "commit_baseurl;" $R | sed -n "1,4p" | sed "s/^ *//" | cut -c1-86 >> $W/links.txt
  grep -n "commit_baseurl" postgres.sgml | expand -t 4 >> $W/links.txt
  echo "--- the first item of 18.6" >> $W/links.txt
  sed -n "75,116p" $R | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/links.txt
  psql -tAc "select name, setting, context from pg_settings where name = 'output_plugin_libraries'" | tr '|' '\n' >> $W/links.txt
  
  echo "=== who wrote it, and where it went" > $W/census.txt
  printf "author lines %s  distinct authors %s\n" "$(grep -c '^Author:' $R)" "$(grep '^Author:' $R | sort -u | grep -c '')" >> $W/census.txt
  grep "^Author:" $R | sed "s/^Author: //; s/ <.*//" | iconv -f UTF-8 -t ASCII//TRANSLIT | sort | uniq -c | sort -rn | sed -n "1,12p" >> $W/census.txt
  echo "--- branches" >> $W/census.txt
  grep "^Branch:" $R | awk '{print $2}' | sort | uniq -c | sort -rn >> $W/census.txt
  printf "branch lines %s  distinct commit hashes %s  naming a release tag %s\n" "$(grep -c '^Branch:' $R)" "$(grep '^Branch:' $R | grep -o '\[[0-9a-f]*\]' | sort -u | grep -c '')" "$(grep -c '^Branch: .*Release:' $R)" >> $W/census.txt
  grep "^Branch:" $R | awk '{for (i=1; i<=NF; i++) if ($i ~ /^20[0-9][0-9]-/) {print $i; break}}' | sort | sed -n '1p;$p' >> $W/census.txt
  echo "--- security" >> $W/census.txt
  printf "CVE mentions %s  distinct %s  items thanking a reporter %s\n" "$(grep -c CVE- $R)" "$(grep -o 'CVE-[0-9]*-[0-9]*' $R | sort -u | grep -c '')" "$(grep -c 'Project thanks' $R)" >> $W/census.txt
  awk '/<sect1 id="release-18/{s=$0; sub(/.*id="/,"",s); sub(/">.*/,"",s)} /CVE-/{n=gsub(/CVE-/,"&"); c[s]+=n} END{for (k in c) printf "%-16s %s\n", k, c[k]}' $R | sort >> $W/census.txt
  printf "items %s  rendered links %s  items with a code example %s\n" "$(grep -c '<listitem>' $R)" "$(grep -c '&sect;' $R)" "$(grep -c '<programlisting>' $R)" >> $W/census.txt
  
  echo "=== which of these are about my cluster" > $W/features.txt
  for K in "logical replication" "partition" "GIN" "pgcrypto" "btree_gist" "ltree" "autovacuum" "pg_dump" "pg_upgrade"; do
    printf "%-22s %s\n" "$K" "$(grep -ci "$K" $R)" >> $W/features.txt
  done
  echo "--- following one of them" >> $W/features.txt
  grep -n -i "reltuples" $R | sed -n "1,6p" | sed "s/^ *//" | cut -c1-86 >> $W/features.txt
  sed -n "1085,1105p" $R | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/features.txt
  sed -n "3218,3231p" $R | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/features.txt
  cd $W
  ls *.txt | paste -sd" " -
checks:
  - name: "one entry, comment and rendering"
    run: cd /home/learner/lab/rn-t2 && test -s item.txt && cat item.txt
    expect: |
      === one entry, the comment first
          <listitem>
      <!--
      Author: Daniel Gustafsson <dgustafsson@postgresql.org>
      Branch: master [d0ecee6de] 2026-08-10 06:37:50 -0700
      Branch: REL_19_STABLE [ba207f58f] 2026-08-10 06:38:06 -0700
      Branch: REL_18_STABLE [fe32b10fc] 2026-08-10 06:38:13 -0700
      Branch: REL_17_STABLE [b05cfc693] 2026-08-10 06:38:19 -0700
      Branch: REL_16_STABLE [6ca6023ca] 2026-08-10 06:38:25 -0700
      Branch: REL_15_STABLE [472ef7e4a] 2026-08-10 06:38:31 -0700
      Branch: REL_14_STABLE [7e29eb6f4] 2026-08-10 06:38:37 -0700
      Author: Jacob Champion <jchampion@postgresql.org>
      Branch: master [49e795414] 2026-08-10 06:37:50 -0700
      Branch: REL_19_STABLE [d97b3f58c] 2026-08-10 06:38:06 -0700
      Branch: REL_18_STABLE [4c5128ca0] 2026-08-10 06:38:13 -0700
      Branch: REL_17_STABLE [7eed42aa8] 2026-08-10 06:38:19 -0700
      Branch: REL_16_STABLE [ba2a63faf] 2026-08-10 06:38:25 -0700
      Branch: REL_15_STABLE [953be116c] 2026-08-10 06:38:31 -0700
      Branch: REL_14_STABLE [e2c48c81f] 2026-08-10 06:38:37 -0700
      -->
           <para>
      --- and the same entry rendered
      Fix contrib/pgcrypto's PGP encryption to detect unsupported ciphers (Daniel
      Gustafsson) S S
      Previously, if OpenSSL rejected the requested cipher (for example, because
      it is running in FIPS mode, or the legacy provider hasn't been loaded),
      pgcrypto failed to notice the failure and simply XOR'd the non-encrypted
      block with the plaintext, rendering the encryption trivially breakable.
      This will typically occur with deprecated or non-FIPS cipher algorithms
      (cipher-algo=blowfish/bf, twofish, cast5, or 3des).
      By default, pgcrypto will now fail to decrypt any messages that were
      affected in this way. To allow retrieval of such data, a new option
      ignore-cipher-failure has been added to pgp_pub_decrypt() and
      pgp_sym_decrypt(). Setting ignore-cipher-failure=1 will restore their
      previous behavior, allowing the faulty encryption wrapper to be stripped
      off:
      pgp_sym_decrypt(encrypted_column, any key, 'ignore-cipher-failure=1')
      Once the affected messages are identified and stripped of their wrappers,
      they can then be re-encrypted with a modern algorithm. It is important
      however that the behavior of OpenSSL be the same as it was when the faulty
      messages were created: if the set of unsupported algorithms is not the
      same, this approach will not work. See the documentation for
      ignore-cipher-failure.
      The PostgreSQL Project thanks Shishir Sharma for reporting this problem.
      (CVE-2026-14663)
      lines 65  comment 20  rendered paragraphs 3  authors 2  branch lines 14  commit links 2
  - name: "the links back to the commits"
    run: cd /home/learner/lab/rn-t2 && test -s links.txt && cat links.txt
    expect: |
      === the links back to the commits
      section markers 760  commit_baseurl uses 760  declared in postgres.sgml release-18.sgml
      78:      <ulink url="&commit_baseurl;2a29b607d">&sect;</ulink>
      79:      <ulink url="&commit_baseurl;82fd68801">&sect;</ulink>
      140:      <ulink url="&commit_baseurl;fe32b10fc">&sect;</ulink>
      141:      <ulink url="&commit_baseurl;4c5128ca0">&sect;</ulink>
      12:<!ENTITY commit_baseurl "https://postgr.es/c/">
      --- the first item of 18.6
      Restrict logical decoding output plugins to the set specified by a new
      server parameter output_plugin_libraries (Jacob Champion) S S
      Previously, a replication user could select any loadable library for
      logical decoding, allowing exploits of various sorts. To allow locking this
      down without breaking setups that worked before, introduce a whitelist of
      allowed output plugins.
      By default, only the output plugins shipped as part of PostgreSQL (pgoutput
      and test_decoding) are included in output_plugin_libraries. Installations
      that rely on other output plugins must add them after updating the server,
      for example
      output_plugin_libraries = 'pgoutput, test_decoding, my_trusted_decoder'
      Additionally, pg_upgrade --check will fail if the output_plugin_libraries
      parameter on the new cluster does not permit the plugins of logical
      replication slots on the old cluster, when migrating from versions 17 and
      later. Make necessary additions to the new cluster's setting before
      performing pg_upgrade.
      The PostgreSQL Project thanks Vladimir Tokarev and Yu Kunpeng for reporting
      this problem. (CVE-2026-6471)
      output_plugin_libraries
      pgoutput, test_decoding
      superuser
  - name: "who wrote it, and where it went"
    run: cd /home/learner/lab/rn-t2 && test -s census.txt && cat census.txt
    expect: |
      === who wrote it, and where it went
      author lines 701  distinct authors 30
          100 Tom Lane
           88 Michael Paquier
           56 Nathan Bossart
           46 Fujii Masao
           39 Heikki Linnakangas
           37 David Rowley
           36 Alvaro Herrera
           35 Peter Eisentraut
           29 Richard Guo
           26 Jeff Davis
           25 Amit Kapila
           22 Masahiko Sawada
      --- branches
          438 REL_18_STABLE
          427 master
          336 REL_17_STABLE
          287 REL_16_STABLE
          253 REL_15_STABLE
          230 REL_14_STABLE
           99 REL_19_STABLE
           28 REL_13_STABLE
      branch lines 2098  distinct commit hashes 2095  naming a release tag 73
      2025-06-24
      2026-08-11
      --- security
      CVE mentions 55  distinct 47  items thanking a reporter 49
      release-18-1     2
      release-18-2     5
      release-18-3     2
      release-18-4     14
      release-18-6     32
      items 569  rendered links 760  items with a code example 4
  - name: "which of these are about my cluster"
    run: cd /home/learner/lab/rn-t2 && test -s features.txt && cat features.txt
    expect: |
      === which of these are about my cluster
      logical replication    16
      partition              52
      GIN                    57
      pgcrypto               19
      btree_gist             7
      ltree                  11
      autovacuum             16
      pg_dump                25
      pg_upgrade             29
      --- following one of them
      37:    about possibly-corrupt <structfield>reltuples</structfield> values for
      1087:      <structname>pg_class</structname>.<structfield>reltuples</structfield>
      1095:      for <structfield>reltuples</structfield>, even Infinity or NaN.
      1100:      will be needed to reset <structfield>reltuples</structfield> to
      1103:      their <structfield>reltuples</structfield> entries look sane.
      1106:SELECT DISTINCT t.oid::regclass, t.reltuples
      Ensure that parallel GIN index builds update the table's pg_class.reltuples
      value correctly (Jan Nidzwetzki, Tomas Vondra) S
      A parallel worker could report an uninitialized value for the number of
      rows it processed, leading to a bogus value for reltuples, even Infinity or
      NaN. Such values could lead to subsequent autovacuum and autoanalyze
      operations never deciding that the table needs to be processed. If so, the
      situation will not self-heal. A manual ANALYZE command, or creation of
      another index, will be needed to reset reltuples to the correct value. If
      you have any tables with GIN indexes, it's recommended to check to see if
      their reltuples entries look sane. A query such as this may be helpful:
      In contrib/btree_gist, fix NaN handling in the float4 and float8 opclasses
      (Bill Kim, Tom Lane) S
      Comparisons, as well as the GiST penalty and distance functions, did not
      account for NaN and would give the wrong answer when handed one. It is
      recommended to reindex btree_gist indexes on float columns after installing
      this update, if there is any possibility that there are NaN entries in
      those columns.
```

```task
id: p-rn-the-promise-and-the-packager
title: "The promise, and the packager"
folder: /home/learner/lab/rn-t3
timeout: 300
setup: |
  set -e
  S=/home/learner/lab/rn-src
  W=/home/learner/lab/rn-t3
  mkdir -p $S
  if [ ! -s $S/postgresql-18.6.tar.gz ]; then
    cd $S && curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz
  fi
  rm -rf $W; mkdir -p $W; cd $W
  tar xf $S/postgresql-18.6.tar.gz
goal: |
  The same tree is unpacked in this folder. This task is the promise underneath a minor
  release and the second publisher who actually ships it to you. The course cluster is
  running and two of the files below ask it questions.
  
  Write four files in this folder.
  
  In `policy.txt`: the line `runtime.sgml` declares the upgrading section on; then its three
  blocks of prose with their markup stripped - the introduction, the paragraph that promises
  a minor release changes nothing, and the paragraphs about major releases - each separated
  by a `---` line.
  
  In `numbers.txt`: the two `#define` lines with their line numbers that are the catalogue
  version and the control version; then what `pg_control_system()` answers on the running
  server and what `server_version_num` is; then how many executables the versioned `bindir`
  holds and all their names, which is what a minor upgrade replaces.
  
  In `packager.txt`: the `configure` argument that puts the distribution's string in every
  version this node reports; then eight `postgresql` packages with their versions; then what
  `/usr/share/doc/postgresql-18` holds, with the symlinks resolved; then the packaged
  changelog's lines and entries and the line each entry starts on; then the packager's
  migration bullets and the upstream Migration section folded the same way, with the line
  count of each and the `diff` between them; then the changelog entry that has no upstream
  release behind it, and how many lines `NEWS.Debian` holds.
  
  In `engines.txt`: the other server engine's version, one line giving its changelog's
  lines and entries and CVE lines and documentation files and anything named release, and
  the top twelve lines of that changelog; then the file based engine's version and source
  identifier, one line giving its changelog's lines and entries and references to
  distribution patches, and the top ten lines of it.
hints:
  - '`runtime.sgml` declares the section at line 1615; the three blocks are 1627 to 1643, 1644 to 1654 and 1655 to 1686. Use the same strip-and-fold pipeline as the other two tasks.'
  - 'The two defines are in `src/include/catalog/catversion.h` and `src/include/catalog/pg_control.h`.'
  - '`pg_config --configure` quotes each argument, so split on the single quote rather than on spaces - the value has spaces in it.'
  - '`ls -l` on the documentation directory shows the link targets; drop its `total` line and strip the trailing blanks the empty columns leave.'
  - 'The changelog is gzipped, so read it with `zcat`, and it is a symlink into the client package. The packager''s bullets are lines 5 to 20 and are already hard wrapped, so join each `+` bullet into one line with `awk` before folding, or the `diff` reports your line breaks rather than the two real differences. The upstream section to compare it with is lines 26 to 51 of `release-18.sgml`. The packaging-only entry is at line 491.'
solution: |
  cd /home/learner/lab/rn-t3
  W=/home/learner/lab/rn-t3
  T=$W/postgresql-18.6
  D=$T/doc/src/sgml
  R=release-18.sgml
  CL=/usr/share/doc/postgresql-client-18/changelog.Debian.gz
  PB='s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g'
  XR='s|<xref +linkend="([^"]+)"[^>]*>|[\1]|g'
  ST='s/<[^>]*>//g'
  EN='s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g'
  TR='s/ *$//'
  JN='{if ($0 ~ /^[+]/) {if (p != "") print p; sub(/^[+] */,""); p=$0} else if ($0 == "") {if (p != "") print p; p=""} else {p = p " " $0}} END{if (p != "") print p}'
  cd $D
  
  echo "=== what the manual promises" > $W/policy.txt
  grep -n '<sect1 id="upgrading"' runtime.sgml >> $W/policy.txt
  for RG in 1627,1643 1644,1654 1655,1686; do
    sed -n "${RG}p" runtime.sgml | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/policy.txt
    echo "---" >> $W/policy.txt
  done
  
  echo "=== the promise, in two numbers" > $W/numbers.txt
  grep -n "define CATALOG_VERSION_NO" $T/src/include/catalog/catversion.h | expand -t 4 >> $W/numbers.txt
  grep -n "define PG_CONTROL_VERSION" $T/src/include/catalog/pg_control.h | expand -t 4 >> $W/numbers.txt
  psql -tAc "select pg_control_version, catalog_version_no from pg_control_system()" >> $W/numbers.txt
  psql -tAc "show server_version_num" >> $W/numbers.txt
  echo "--- what a minor upgrade replaces" >> $W/numbers.txt
  printf "executables in the versioned bindir %s\n" "$(ls /usr/lib/postgresql/18/bin | grep -c '')" >> $W/numbers.txt
  ls /usr/lib/postgresql/18/bin | paste -sd" " - | fold -s -w 76 | sed "$TR" >> $W/numbers.txt
  
  echo "=== who actually ships you the release" > $W/packager.txt
  pg_config --configure | tr "'" "\n" | grep -i "extra-version" >> $W/packager.txt
  dpkg -l | awk '/postgresql/ {printf "%-26s %s\n", $2, $3}' | sed -n "1,8p" >> $W/packager.txt
  ls -l /usr/share/doc/postgresql-18/ | tail -n +2 | awk '{print $1, $9, $10, $11}' | sed "$TR" >> $W/packager.txt
  printf "changelog lines %s  entries %s\n" "$(zcat $CL | grep -c '')" "$(zcat $CL | grep -cE '^postgresql')" >> $W/packager.txt
  zcat $CL | grep -nE "^postgresql" | expand -t 4 >> $W/packager.txt
  echo "--- the same words twice" >> $W/packager.txt
  zcat $CL | sed -n "5,20p" | sed "s/^ *//" | awk "$JN" | fold -s -w 76 | sed "$TR" > $W/pkg.txt
  sed -n "26,51p" $R | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" > $W/up.txt
  wc -l $W/pkg.txt $W/up.txt | sed "s|$W/||" | expand -t 8 >> $W/packager.txt
  diff $W/pkg.txt $W/up.txt >> $W/packager.txt
  echo "--- a revision with no upstream release behind it" >> $W/packager.txt
  zcat $CL | sed -n "491,497p" | sed "$TR" >> $W/packager.txt
  printf "NEWS lines %s\n" "$(zcat /usr/share/doc/postgresql-18/NEWS.Debian.gz | grep -c '')" >> $W/packager.txt
  
  echo "=== the other two engines" > $W/engines.txt
  mysql --version >> $W/engines.txt
  printf "mysql changelog lines %s  entries %s  CVE lines %s  doc files %s  anything named release %s\n" "$(zcat /usr/share/doc/mysql-server/changelog.Debian.gz | grep -c '')" "$(zcat /usr/share/doc/mysql-server/changelog.Debian.gz | grep -cE '^mysql')" "$(zcat /usr/share/doc/mysql-server/changelog.Debian.gz | grep -c CVE-)" "$(ls /usr/share/doc/mysql-server /usr/share/doc/mysql-client /usr/share/doc/mysql-common | grep -c '')" "$(find /usr/share/doc -iname '*release*' 2> /dev/null | grep -ci mysql)" >> $W/engines.txt
  zcat /usr/share/doc/mysql-server/changelog.Debian.gz | sed -n "1,12p" | sed "$TR" >> $W/engines.txt
  echo "--- and the file based one" >> $W/engines.txt
  sqlite3 :memory: "select sqlite_version(), sqlite_source_id()" >> $W/engines.txt
  printf "sqlite changelog lines %s  entries %s  distribution patches %s\n" "$(zcat /usr/share/doc/sqlite3/changelog.Debian.gz | grep -c '')" "$(zcat /usr/share/doc/sqlite3/changelog.Debian.gz | grep -cE '^sqlite3')" "$(zcat /usr/share/doc/sqlite3/changelog.Debian.gz | grep -c 'debian/patches')" >> $W/engines.txt
  zcat /usr/share/doc/sqlite3/changelog.Debian.gz | sed -n "1,10p" | sed "$TR" >> $W/engines.txt
  cd $W
  rm -f pkg.txt up.txt
  ls *.txt | paste -sd" " -
checks:
  - name: "what the manual promises"
    run: cd /home/learner/lab/rn-t3 && test -s policy.txt && cat policy.txt
    expect: |
      === what the manual promises
      1615: <sect1 id="upgrading">
      This section discusses how to upgrade your database data from one
      PostgreSQL release to a newer one.
      Current PostgreSQL version numbers consist of a major and a minor version
      number. For example, in the version number 10.1, the 10 is the major
      version number and the 1 is the minor version number, meaning this would be
      the first minor release of the major release 10. For releases before
      PostgreSQL version 10.0, version numbers consist of three numbers, for
      example, 9.5.3. In those cases, the major version consists of the first two
      digit groups of the version number, e.g., 9.5, and the minor version is the
      third number, e.g., 3, meaning this would be the third minor release of the
      major release 9.5.
      ---
      Minor releases never change the internal storage format and are always
      compatible with earlier and later minor releases of the same major version
      number. For example, version 10.1 is compatible with version 10.0 and
      version 10.6. Similarly, for example, 9.5.3 is compatible with 9.5.0,
      9.5.1, and 9.5.6. To update between compatible versions, you simply replace
      the executables while the server is down and restart the server. The data
      directory remains unchanged -- minor upgrades are that simple.
      ---
      For major releases of PostgreSQL, the internal data storage format is
      subject to change, thus complicating upgrades. The traditional method for
      moving data to a new major version is to dump and restore the database,
      though this can be slow. A faster method is [pgupgrade]. Replication
      methods are also available, as discussed below. (If you are using a
      pre-packaged version of PostgreSQL, it may provide scripts to assist with
      major version upgrades. Consult the package-level documentation for
      details.)
      New major versions also typically introduce some user-visible
      incompatibilities, so application programming changes might be required.
      All user-visible changes are listed in the release notes ([release]); pay
      particular attention to the section labeled "Migration". Though you can
      upgrade from one major version to another without upgrading to intervening
      versions, you should read the major release notes of all intervening
      versions.
      Cautious users will want to test their client applications on the new
      version before switching over fully; therefore, it's often a good idea to
      set up concurrent installations of old and new versions. When testing a
      PostgreSQL major upgrade, consider the following categories of possible
      changes:
      ---
  - name: "the promise, in two numbers"
    run: cd /home/learner/lab/rn-t3 && test -s numbers.txt && cat numbers.txt
    expect: |
      === the promise, in two numbers
      60:#define CATALOG_VERSION_NO   202506291
      25:#define PG_CONTROL_VERSION   1800
      1800|202506291
      180006
      --- what a minor upgrade replaces
      executables in the versioned bindir 38
      clusterdb createdb createuser dropdb dropuser initdb oid2name pg_amcheck
      pg_archivecleanup pg_basebackup pg_bsd_indent pg_checksums pg_combinebackup
      pg_config pg_controldata pg_createsubscriber pg_ctl pg_dump pg_dumpall
      pg_isready pg_receivewal pg_recvlogical pg_resetwal pg_restore pg_rewind
      pg_test_fsync pg_test_timing pg_upgrade pg_verifybackup pg_waldump
      pg_walsummary pgbench pgindent postgres psql reindexdb vacuumdb vacuumlo
  - name: "who actually ships you the release"
    run: cd /home/learner/lab/rn-t3 && test -s packager.txt && cat packager.txt
    expect: |
      === who actually ships you the release
      --with-extra-version= (Ubuntu 18.6-0ubuntu0.26.04.1)
      postgresql                 18+290ubuntu1
      postgresql-18              18.6-0ubuntu0.26.04.1
      postgresql-18-jit          18.6-0ubuntu0.26.04.1
      postgresql-client-18       18.6-0ubuntu0.26.04.1
      postgresql-client-common   290ubuntu1
      postgresql-common          290ubuntu1
      postgresql-plperl-18       18.6-0ubuntu0.26.04.1
      postgresql-plpython3-18    18.6-0ubuntu0.26.04.1
      -rw-r--r-- NEWS.Debian.gz
      lrwxrwxrwx README.Debian.gz -> ../postgresql-common/README.Debian.gz
      lrwxrwxrwx changelog.Debian.gz -> ../postgresql-client-18/changelog.Debian.gz
      -rw-r--r-- copyright
      drwxr-xr-x examples
      changelog lines 554  entries 10
      1:postgresql-18 (18.6-0ubuntu0.26.04.1) resolute-security; urgency=medium
      264:postgresql-18 (18.4-0ubuntu0.26.04.1) resolute-security; urgency=medium
      376:postgresql-18 (18.3-1) unstable; urgency=medium
      428:postgresql-18 (18.2-1) unstable; urgency=medium
      491:postgresql-18 (18.1-2) unstable; urgency=medium
      497:postgresql-18 (18.1-1) unstable; urgency=medium
      526:postgresql-18 (18.0-1) unstable; urgency=medium
      533:postgresql-18 (18~rc1-3) unstable; urgency=medium
      539:postgresql-18 (18~rc1-2) unstable; urgency=medium
      547:postgresql-18 (18~rc1-1) experimental; urgency=medium
      --- the same words twice
        10 pkg.txt
         9 up.txt
        19 total
      1d0
      < Note: 18.5 was never released, due to a regression discovered post-wrap.
      9,10c8,9
      < Also, if you are upgrading from a version earlier than 18.2, see those
      < release notes as well please.
      ---
      > Also, if you are upgrading from a version earlier than 18.2, see
      > [release-18-2].
      --- a revision with no upstream release behind it
      postgresql-18 (18.1-2) unstable; urgency=medium
      
        * Fix build with LLVM 21.
      
       -- Christoph Berg <myon@debian.org>  Thu, 11 Dec 2025 17:37:16 +0100
      
      postgresql-18 (18.1-1) unstable; urgency=medium
      NEWS lines 366
  - name: "the other two engines"
    run: cd /home/learner/lab/rn-t3 && test -s engines.txt && cat engines.txt
    expect: |
      === the other two engines
      mysql  Ver 8.4.11-0ubuntu0.26.04.1 for Linux on aarch64 ((Ubuntu))
      mysql changelog lines 386  entries 27  CVE lines 69  doc files 17  anything named release 0
      mysql-8.4 (8.4.11-0ubuntu0.26.04.1) resolute-security; urgency=medium
      
        * SECURITY UPDATE: Update to 8.4.11 to fix security issues
          - CVE-2026-46936, CVE-2026-47012, CVE-2026-47023, CVE-2026-47052,
            CVE-2026-47064, CVE-2026-60145, CVE-2026-60163, CVE-2026-60177,
            CVE-2026-60178, CVE-2026-60182, CVE-2026-60183, CVE-2026-60184,
            CVE-2026-60185, CVE-2026-60186, CVE-2026-60187, CVE-2026-60188,
            CVE-2026-60189, CVE-2026-60190, CVE-2026-60191, CVE-2026-60315,
            CVE-2026-60316, CVE-2026-60331, CVE-2026-60332, CVE-2026-60585,
            CVE-2026-60747, CVE-2026-61081, CVE-2026-61094, CVE-2026-61096,
            CVE-2026-61109
      
      --- and the file based one
      3.46.1|2024-08-13 09:16:08 c9c2ab54ba1f5f46360f1b4f35d849cd3f080e6fc2b6c60e91b16c63f69aalt1
      sqlite changelog lines 203  entries 24  distribution patches 4
      sqlite3 (3.46.1-9ubuntu0.3) resolute-security; urgency=medium
      
        * SECURITY UPDATE: buffer overflow via integer truncation in sqlar extension
          - debian/patches/CVE-2026-39113.patch: change sqlite3_value_int() to
            sqlite3_value_int64() in sqlarUncompressFunc() in ext/misc/sqlar.c to
            prevent 32-bit truncation of the decompressed size, which caused an
            undersized buffer allocation and heap buffer overflow via uncompress().
          - CVE-2026-39113
      
       -- Leonidas Da Silva Barbosa <leo.barbosa@canonical.com>  Thu, 03 Sep 2026 11:45:25 -0300
```
