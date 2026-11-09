---
id: the-documentation
title: "The documentation"
objective: "Build the manual from the source tree, and say how a change to it is proposed."
objectives:
  - "Read the manual as source - the book, the file lists, a reference page, and the ids that become its URLs."
  - "Run the documentation build, and name every generator it runs and the first tool it needs."
  - "Compare the reference pages in the tree with the man pages a packager built from them."
  - "Say where a documentation change is sent, and what the project's two written conventions require."
---

Four lessons of this module have read the tree, built it, and run both of its
test suites. Every one of them used the manual to do it, and none of them asked
where the manual comes from.

It comes from the same tarball. `doc/src/sgml` holds three hundred and
eighty nine files of DocBook XML, a hundred and seventy of them one per
chapter and two hundred and nineteen one per statement or program, and
everything you have read on the website or in a `man` page this whole course
was built out of those files by the same `make` that builds the server. The
manual is not generated from the code and it is not written somewhere else and
copied in. It is source, it sits beside the code, and a patch that changes
behaviour is expected to change it in the same commit.

That makes three questions worth answering before you ever send a patch. What
is the manual made of, so that you can find the paragraph you need to change.
What does it take to build, so that you can see your change rendered. And how
does a correction reach the project, which is a different answer from how a
code change reaches it.

This node answers the second question in a way a working machine would not,
and that is useful rather than a nuisance. Not one of the documentation tools
is installed here - no `xmllint`, no `xsltproc`, no DocBook DTD, no
stylesheets - so `make html` cannot finish. But it does not refuse at the
door either. It runs six code generators first, and those six are the part of
the build that belongs to this project rather than to DocBook, so watching
where it stops tells you exactly which half of the build is the project's own.
And the finished article is on this node already: two hundred and twenty `man`
pages that the packager built from these very files, which we can read from
both ends, source and rendering, and compare.

## The lab

A folder, the tarball from the previous lessons unpacked in it, and no cluster
of our own - nothing in this lesson starts a server.

```console runnable
$ cd /home/learner/lab && rm -rf dg && mkdir dg && cd dg && mkdir w && (cp /home/learner/lab/tp/postgresql-18.6.tar.gz . 2> /dev/null || curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz) && tar xf postgresql-18.6.tar.gz && du -sm . | expand -t 8 && pg_config --version && pgrep -c -x postgres
184     .
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
9
```

A hundred and eighty four megabytes is the tree plus the twenty nine megabyte
archive beside it. `pg_config --version` is the packaged server, 18.6, the same
release as the tree, which is what lets us compare a page in the tree with the
same page installed. The nine processes are the course cluster, and they stay
untouched throughout.

## The doc directory

`doc` at the top of the tree is not the manual. It is five entries, and three
of them are three lines long each.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6 && ls -F doc && wc -l doc/KNOWN_BUGS doc/MISSING_FEATURES doc/TODO | expand -t 8
KNOWN_BUGS
MISSING_FEATURES
Makefile
TODO
src/
  3 doc/KNOWN_BUGS
  3 doc/MISSING_FEATURES
  3 doc/TODO
  9 total
```

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6 && cat doc/TODO | expand -t 8
The TODO list is now maintained at:

        https://wiki.postgresql.org/wiki/Todo
```

`KNOWN_BUGS`, `MISSING_FEATURES` and `TODO` are not lists. Each is a pointer at
the wiki, because a file in a release tarball is frozen the day the tarball is
made and a bug list has to be live. That is worth noticing rather than
skipping: the project deliberately keeps nothing in the tree that would go
stale between releases.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6 && ls doc/src && wc -l doc/Makefile doc/src/Makefile | expand -t 8
Makefile
sgml
 16 doc/Makefile
  8 doc/src/Makefile
 24 total
```

So `doc` holds two makefiles of sixteen and eight lines, which only recurse,
and one directory. Everything else in this lesson is under `doc/src/sgml`.

## The manual as files

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && printf "chapter files %s  reference pages %s  stylesheets %s  other %s\n" "$(ls *.sgml | grep -c '')" "$(ls ref/*.sgml | grep -c '')" "$(ls *.xsl | grep -c '')" "$(ls | grep -vc 'sgml$')"
chapter files 170  reference pages 219  stylesheets 9  other 25
```

Four numbers and they are the whole shape of the manual. A hundred and seventy
chapter files at the top, one per chapter of the book. Two hundred and nineteen
under `ref`, one per SQL statement and one per program - those are the
reference pages, and they are the ones that also become `man` pages. Nine XSL
stylesheets, which are the build's own instructions for turning DocBook into
each output format. And twenty five other entries.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && ls | grep -v "\.sgml$" | paste -sd" " - | fold -w 76
Makefile README.links README.non-ASCII generate-errcodes-table.pl generate-k
eywords-table.pl generate-targets-meson.pl images keywords meson.build mk_fe
ature_tables.pl ref stylesheet-common.xsl stylesheet-fo.xsl stylesheet-html-
common.xsl stylesheet-html-nochunk.xsl stylesheet-man.xsl stylesheet-speedup
-common.xsl stylesheet-speedup-xhtml.xsl stylesheet-text.xsl stylesheet.css 
stylesheet.css.xml stylesheet.xsl targets-meson.txt version.sgml.in xmltools
_dep_wrapper
```

Those twenty five are worth reading one by one, because between them they are
every moving part of the build. `Makefile` is the build. `README.links` and
`README.non-ASCII` are two conventions written down, and we read both later.
The four `.pl` files are code generators - `generate-errcodes-table.pl`,
`generate-keywords-table.pl`, `generate-targets-meson.pl` and
`mk_feature_tables.pl` - and the whole point of them is that they write
chapters of the manual out of files that live under `src`. `images` holds the
figures, `keywords` holds the standard's keyword lists, and `ref` is the
reference pages. `meson.build` is the second build system. Nine
`stylesheet*` entries are the XSL plus a CSS file and an XML file that
generates it. `targets-meson.txt` is an input to one of the generators,
`version.sgml.in` is a template, and `xmltools_dep_wrapper` is a shim that
makes the dependency tracking work with tools that do not report what they
read.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && wc -l *.sgml | sort -rn | sed -n "2,9p" | expand -t 8
  32046 func.sgml
  13518 release-18.sgml
  13122 config.sgml
  11330 libpq.sgml
  10094 ecpg.sgml
   9776 catalogs.sgml
   8680 information_schema.sgml
   7892 protocol.sgml
```

The biggest chapter is `func.sgml` at thirty two thousand lines, which is every
built-in function, and the second is the release notes for this major version
at thirteen thousand five hundred. Then the configuration chapter, `libpq`, the
embedded SQL chapter, the catalogue chapter, the information schema and the
protocol. Every one of those has been the subject of a lesson in this course,
and the sizes line up with how much there was to say.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && wc -l ref/*.sgml | sort -rn | sed -n "2,7p" | expand -t 8
   5754 ref/psql-ref.sgml
   2995 ref/pgbench.sgml
   2624 ref/create_table.sgml
   2213 ref/select.sgml
   1905 ref/pg_dump.sgml
   1880 ref/alter_table.sgml
```

Among the reference pages the ordering is just as honest. `psql` is five
thousand seven hundred lines - a reference page that is longer than most
chapters, which the lesson on `psql` would have led you to expect. Then
`pgbench`, then `CREATE TABLE`, then `SELECT`, then `pg_dump`, then
`ALTER TABLE`.

## How big it is

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && cat *.sgml ref/*.sgml > /home/learner/lab/dg/w/all.sgml && printf "files %s  lines %s  words %s  megabytes %s\n" "$(ls *.sgml ref/*.sgml | grep -c '')" "$(grep -c '' /home/learner/lab/dg/w/all.sgml)" "$(wc -w < /home/learner/lab/dg/w/all.sgml)" "$(du -m /home/learner/lab/dg/w/all.sgml | cut -f1)" && printf "words with the markup stripped %s\n" "$(sed "s/<[^>]*>//g" /home/learner/lab/dg/w/all.sgml | wc -w)"
files 389  lines 335972  words 1232794  megabytes 12
words with the markup stripped 1070248
```

Three hundred and thirty six thousand lines and one and a quarter million
words, in twelve megabytes. The second number is the one to hold on to: strip
every tag and attribute out and a million and seventy thousand words are left,
so about thirteen per cent of the manual by word count is markup. For a
reference manual with this much cross-linking that is a low proportion, and the
reason is that DocBook tags are semantic rather than visual. There is no
markup here that says bold or twelve point; there is markup that says this is a
function name, this is a parameter, this is a literal, and the stylesheets
decide what that looks like.

## The book

One file is the book, and it is small. `postgres.sgml` is two hundred and
ninety four lines and holds almost no prose at all.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && sed -n "3,22p" postgres.sgml | expand -t 4 | cut -c1-74 | sed -E "s/[[:space:]]+$//"
<!DOCTYPE book PUBLIC "-//OASIS//DTD DocBook XML V4.5//EN"
          "http://www.oasis-open.org/docbook/xml/4.5/docbookx.dtd"
[

<!ENTITY % version SYSTEM "version.sgml">
%version;
<!ENTITY % filelist SYSTEM "filelist.sgml">
%filelist;

<!ENTITY commit_baseurl "https://postgr.es/c/">
<!ENTITY reference  SYSTEM "reference.sgml">

<!--
Zero-width space.  Use this to allow line breaks at desirable places in
table cells, examples, etc. without causing an unwanted space when the
break is not needed in a wider output rendering.
-->
<!ENTITY zwsp "&#x200B;">

]>
```

The first two lines are the declaration that pins everything else: DocBook XML
version 4.5, by its public identifier and its URL. The manual chapter we read
later says you cannot use a later or an earlier version, and this is where that
requirement is written into the source.

What follows the `[` is the internal subset, and it is five entity
declarations. Two of them are parameter entities that pull in other files and
immediately reference them, which is how `version.sgml` and `filelist.sgml`
get merged into this document. `commit_baseurl` is a string, and we come back
to it at the end of the lesson. `reference` is the reference part. And `zwsp` is
a zero-width space with a comment explaining what it is for, which is to let a
table cell break a long word without putting a visible space in the narrower
renderings.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && printf "entity declarations %s  entity references %s\n" "$(grep -c '<!ENTITY' postgres.sgml)" "$(grep -cE '^ *&[a-zA-Z0-9.-]+;' postgres.sgml)" && grep -n "<part id=" postgres.sgml | expand -t 4
entity declarations 5  entity references 88
36: <part id="tutorial">
67: <part id="sql">
119: <part id="admin">
173: <part id="client-interfaces">
197: <part id="server-programming">
238: <part id="internals">
271: <part id="appendixes">
```

Five declarations and eighty eight references. The eighty eight are the
chapters, each pulled in by name, and the seven `<part>` elements are the
divisions of the book you see in the table of contents on the website:
tutorial, SQL, admin, client interfaces, server programming, internals and
appendixes.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && sed -n "36,46p" postgres.sgml | expand -t 4 | sed -E "s/[[:space:]]+$//"
 <part id="tutorial">
  <title>Tutorial</title>

  <partintro>
   <para>
    Welcome to the <productname>PostgreSQL</productname> Tutorial.  The
    tutorial is intended to give an introduction
    to <productname>PostgreSQL</productname>, relational database
    concepts, and the SQL language. We assume some general knowledge about
    how to use computers and no particular Unix or programming experience is
    required.  This tutorial is intended to provide hands-on experience with
```

And this is all a part is. A title, a `partintro` with a couple of paragraphs,
and then the entity references for its chapters. The book is an index; the
chapters are the files.

## The file list

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && wc -l filelist.sgml | expand -t 8 && printf "entities declared %s\n" "$(grep -c '<!ENTITY' filelist.sgml)" && sed -n "3,13p" filelist.sgml | expand -t 4
205 filelist.sgml
entities declared 178
<!ENTITY history    SYSTEM "history.sgml">
<!ENTITY info       SYSTEM "info.sgml">
<!ENTITY intro      SYSTEM "intro.sgml">
<!ENTITY legal      SYSTEM "legal.sgml">
<!ENTITY notation   SYSTEM "notation.sgml">
<!ENTITY problems   SYSTEM "problems.sgml">

<!-- tutorial -->
<!ENTITY advanced   SYSTEM "advanced.sgml">
<!ENTITY query      SYSTEM "query.sgml">
<!ENTITY start      SYSTEM "start.sgml">
```

A hundred and seventy eight entities in two hundred and five lines, one per
chapter file, grouped by part with a comment per group. This file exists so
that `postgres.sgml` can say `&advanced;` and have it mean
`advanced.sgml`, and so that one place names every file in the manual. If you
add a chapter you add it in two places: here, and in the part that should hold
it.

## The reference part

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && wc -l reference.sgml | expand -t 8 && printf "entity references %s\n" "$(grep -cE '^ *&[a-zA-Z0-9.-]+;' reference.sgml)" && grep -n "<reference id=" reference.sgml | expand -t 4
298 reference.sgml
entity references 218
22: <reference id="sql-commands">
222: <reference id="reference-client">
268: <reference id="reference-server">
```

`reference.sgml` is the same idea one level down. Two hundred and eighteen
entity references, and three `<reference>` elements that are the three groups
of reference pages: SQL commands, client applications, server applications.
That division is why `man 7 SELECT` and `man 1 psql` are in different `man`
sections, which we get to later.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && sed -n "6,20p" reference.sgml | sed "s/<[^>]*>//g" | grep -v "^ *$" | sed "s/^ *//" | fold -w 76 | sed -E "s/[[:space:]]+$//"
The entries in this Reference are meant to provide in reasonable
length an authoritative, complete, and formal summary about their
respective subjects.  More information about the use of
PostgreSQL, in narrative, tutorial, or
example form, can be found in other parts of this book.  See the
cross-references listed on each reference page.
The reference entries are also available as traditional
man pages.
```

Fifteen lines of prose at the top of that file is the project telling you what
a reference page is for. Two things in it are the whole policy. "Authoritative,
complete, and formal" is the register - a reference page is not a tutorial and
not a how-to. And "also available as traditional man pages" is a constraint on
how you write one, because whatever you put in a reference page has to survive
being rendered as troff with no links and no colour.

## What the markup is made of

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && grep -ohE "<[a-z][a-z0-9]*" /home/learner/lab/dg/w/all.sgml | sort | uniq -c | sort -rn | head -20 | expand -t 8
  28739 <para
  24142 <literal
   9406 <entry
   8510 <replaceable
   7586 <type
   7434 <listitem
   6050 <term
   5838 <row
   5320 <command
   5252 <varlistentry
   4982 <xref
   4483 <function
   4353 <title
   3467 <primary
   3467 <indexterm
   3449 <structfield
   2682 <productname
   2629 <programlisting
   2608 <option
   2453 <parameter
```

Twenty elements, and this is a fair description of what writing for this manual
actually involves. `para` twenty eight thousand times is prose. `literal`
twenty four thousand times is the second most common thing in the whole manual,
which tells you the register better than any style guide: nearly every
paragraph names something exactly. Then the table elements - `entry` and
`row` - and `replaceable`, which is the placeholder in a syntax synopsis, and
`type`, and the list elements, and `command`, and `xref`, which is a
cross-reference, four thousand nine hundred and eighty two of them.

## One reference page

A page is a `refentry`, and the first thirty lines of `SELECT` hold every part
of the header.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && sed -n "1,30p" ref/select.sgml | expand -t 4 | cut -c1-74 | sed -E "s/[[:space:]]+$//"
<!--
doc/src/sgml/ref/select.sgml
PostgreSQL documentation
-->

<refentry id="sql-select">
 <indexterm zone="sql-select">
  <primary>SELECT</primary>
 </indexterm>

 <indexterm zone="sql-select">
  <primary>TABLE command</primary>
 </indexterm>

 <indexterm zone="sql-select">
  <primary>WITH</primary>
  <secondary>in SELECT</secondary>
 </indexterm>

 <refmeta>
  <refentrytitle>SELECT</refentrytitle>
  <manvolnum>7</manvolnum>
  <refmiscinfo>SQL - Language Statements</refmiscinfo>
 </refmeta>

 <refnamediv>
  <refname>SELECT</refname>
  <refname>TABLE</refname>
  <refname>WITH</refname>
  <refpurpose>retrieve rows from a table or view</refpurpose>
```

The id is `sql-select`, and that id is not decoration - it is the name of the
HTML file this page becomes, which we prove later. The three `<indexterm>`
elements with `zone="sql-select"` are three index entries all pointing at this
page, which is how `TABLE` and `WITH` get into the index without having pages
of their own. `refmeta` carries the `man` section, `7`, and a
`refmiscinfo` that becomes the centre of the `man` page's header line.

And then `refnamediv`, which is the part worth reading twice. This page has
three `<refname>` elements, because `SELECT`, `TABLE` and `WITH` are one
statement documented once, and one `<refpurpose>`, the half-sentence that
appears in the NAME section.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && printf "refentry %s  refname %s  refpurpose %s  manvolnum %s\n" "$(grep -ohE '<refentry[ >]' *.sgml ref/*.sgml | grep -c '')" "$(grep -oh '<refname>' *.sgml ref/*.sgml | grep -c '')" "$(grep -oh '<refpurpose>' *.sgml ref/*.sgml | grep -c '')" "$(grep -oh '<manvolnum>' *.sgml ref/*.sgml | grep -c '')" && grep -ho "<manvolnum>[0-9]*</manvolnum>" *.sgml ref/*.sgml | sed "s|<manvolnum>||; s|</manvolnum>||" | sort | uniq -c | expand -t 8
refentry 309  refname 314  refpurpose 309  manvolnum 293
     38 1
     72 3
    183 7
```

Three hundred and nine reference pages in the tree. Three hundred and fourteen
names over those pages, so five pages carry more than one name. Three hundred
and nine purposes, exactly one per page. And two hundred and ninety three
`manvolnum` elements, which is sixteen fewer than the page count: sixteen
reference pages are not `man` pages at all.

The split of the two hundred and ninety three is the three `man` sections.
Thirty eight in section 1, which is programs. Seventy two in section 3, which
is library functions. A hundred and eighty three in section 7, which on this
system is miscellaneous and is where the project puts SQL statements.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && grep -l "<refentry" *.sgml | paste -sd" " - && printf "reference pages under ref: %s of %s files\n" "$(grep -l '<refentry' ref/*.sgml | grep -c '')" "$(ls ref/*.sgml | grep -c '')" && grep -L "<refentry" ref/*.sgml
config.sgml dblink.sgml ecpg.sgml installation.sgml oid2name.sgml plperl.sgml spi.sgml vacuumlo.sgml
reference pages under ref: 218 of 219 files
ref/allfiles.sgml
```

Two hundred and eighteen of the two hundred and nineteen files under `ref` hold
a reference page; the exception is `allfiles.sgml`, which is the file list for
that directory, exactly like `filelist.sgml` one level up. And eight files
outside `ref` hold reference pages too. Those eight are the reason the counts
do not divide evenly: `spi.sgml` is one file holding the whole Server
Programming Interface, which is where the seventy two section 3 pages live, and
`dblink.sgml`, `oid2name.sgml` and `vacuumlo.sgml` are contrib modules
documented as pages inside their chapters.

## The style guide

The project has a written standard for those pages, and it is in the tree
rather than on a wiki.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && sed -n "/<title>Reference Pages<\/title>/,/Compatibility<\/term>/p" docguide.sgml | sed "s/<[^>]*>//g" | grep -v "^ *$" | sed "s/^ *//" | fold -w 76 | head -32 | sed -E "s/[[:space:]]+$//"
Reference Pages
Reference pages should follow a standard layout.  This allows
users to find the desired information more quickly, and it also
encourages writers to document all relevant aspects of a command.
Consistency is not only desired among
PostgreSQL reference pages, but also
with reference pages provided by the operating system and other
packages.  Hence the following guidelines have been developed.
They are for the most part consistent with similar guidelines
established by various operating systems.
Reference pages that describe executable commands should contain
the following sections, in this order.  Sections that do not apply
can be omitted.  Additional top-level sections should only be used
in special circumstances; often that information belongs in the
Usage section.
Name
This section is generated automatically.  It contains the
command name and a half-sentence summary of its functionality.
Synopsis
This section contains the syntax diagram of the command.  The
synopsis should normally not list each command-line option;
that is done below.  Instead, list the major components of the
command line, such as where input and output files go.
Description
Several paragraphs explaining what the command does.
Options
A list describing each command-line option.  If there are a
lot of options, subsections can be used.
Exit Status
If the program uses 0 for success and non-zero for failure,
then you do not need to document it.  If there is a meaning
behind the different non-zero exit codes, list them here.
```

Read the reasoning, not just the list. Consistency is wanted inside this manual
and also with the `man` pages of the operating system, which is why the section
order is the one every Unix manual uses. NAME is generated automatically,
because it comes from `refname` and `refpurpose`. The synopsis "should
normally not list each command-line option" - that is what the options list is
for. And the note on exit status is the kind of rule only a documentation style
guide would state: if a program exits nought on success and non-nought on
failure, do not bother documenting it, because that is the default every reader
already assumes.

## Ids and links

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && printf "id attributes %s  xreflabel %s  linkend %s  xref %s  link %s  ulink %s\n" "$(grep -ohE 'id="[^"]+"' /home/learner/lab/dg/w/all.sgml | grep -c '')" "$(grep -c xreflabel /home/learner/lab/dg/w/all.sgml)" "$(grep -ohE 'linkend="[^"]+"' /home/learner/lab/dg/w/all.sgml | grep -c '')" "$(grep -c '<xref' /home/learner/lab/dg/w/all.sgml)" "$(grep -c '<link ' /home/learner/lab/dg/w/all.sgml)" "$(grep -c '<ulink' /home/learner/lab/dg/w/all.sgml)"
id attributes 5122  xreflabel 646  linkend 7059  xref 4891  link 1484  ulink 1041
```

Five thousand one hundred and twenty two id attributes and seven thousand and
fifty nine `linkend` attributes, which means the manual is linked to itself
seven thousand times. The `linkend` attributes split three ways:
four thousand eight hundred and ninety one `<xref>` elements, which generate
their own text out of the target's title; one thousand four hundred and eighty
four `<link>` elements, which supply their own text; and one thousand and forty
one `<ulink>` elements, which point outside the document at a URL. There are
also six hundred and forty six `xreflabel` attributes, which are what a target
provides when its own title would read badly inside a sentence.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && grep -ohE 'id="[^"]+"' /home/learner/lab/dg/w/all.sgml | sed "s/id=\"//; s/\"//" | sort > /home/learner/lab/dg/w/ids.txt && grep -ohE 'linkend="[^"]+"' /home/learner/lab/dg/w/all.sgml | sed "s/linkend=\"//; s/\"//" | sort -u > /home/learner/lab/dg/w/links.txt && sort -u /home/learner/lab/dg/w/ids.txt > /home/learner/lab/dg/w/idsu.txt && printf "distinct ids %s  distinct linkends %s  duplicate ids %s  dangling linkends %s\n" "$(grep -c '' /home/learner/lab/dg/w/idsu.txt)" "$(grep -c '' /home/learner/lab/dg/w/links.txt)" "$(uniq -d /home/learner/lab/dg/w/ids.txt | grep -c '')" "$(comm -13 /home/learner/lab/dg/w/idsu.txt /home/learner/lab/dg/w/links.txt | grep -c '')" && comm -13 /home/learner/lab/dg/w/idsu.txt /home/learner/lab/dg/w/links.txt
distinct ids 5122  distinct linkends 2165  duplicate ids 0  dangling linkends 11
keywords-table
targets-meson-documentation
wait-event-activity-table
wait-event-bufferpin-table
wait-event-client-table
wait-event-extension-table
wait-event-io-table
wait-event-ipc-table
wait-event-lock-table
wait-event-lwlock-table
wait-event-timeout-table
```

Now the part that is a finding rather than a count. Five thousand one hundred
and twenty two ids and no duplicates, which the build would catch anyway. Two
thousand one hundred and sixty five distinct link targets, so about forty two
per cent of the ids are linked to by something and the rest exist to be
bookmarked or to name a file. And eleven links point at ids that do not exist
in the tree.

Look at the eleven names before assuming the manual is broken. `keywords-table`
is the SQL key word table. Nine of them are `wait-event-*-table`. And
`targets-meson-documentation` is a list of build targets. Every one of those
eleven is a table that is generated during the build, which is the next
section, and all eleven resolve the moment `make` has run. A dangling link in
a pristine tree is not a defect here; it is the tree telling you which parts of
itself are missing.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && printf "indexterm %s  primary %s  secondary %s  zone attribute %s  citerefentry %s\n" "$(grep -c '<indexterm' /home/learner/lab/dg/w/all.sgml)" "$(grep -c '<primary' /home/learner/lab/dg/w/all.sgml)" "$(grep -c '<secondary' /home/learner/lab/dg/w/all.sgml)" "$(grep -c 'indexterm zone' /home/learner/lab/dg/w/all.sgml)" "$(grep -c '<citerefentry' /home/learner/lab/dg/w/all.sgml)"
indexterm 3466  primary 3466  secondary 567  zone attribute 885  citerefentry 4
```

The index terms are the other half of the markup you would not guess. Three
thousand four hundred and sixty six lines carry an `<indexterm>`, and eight
hundred and eighty five of those carry a `zone` attribute, which points the
index entry at a part of the document rather than at the spot where the term is
written. The index of the PostgreSQL manual is hand-built, term by term, in the
prose. And the small discrepancy with the element census is worth a sentence:
that census counted three thousand four hundred and sixty seven `<indexterm`
matches and this block counts three thousand four hundred and sixty six lines,
so exactly one line in the manual holds two index terms.

## What is not here yet

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && for F in version.sgml features-supported.sgml features-unsupported.sgml errcodes-table.sgml keywords-table.sgml targets-meson.sgml wait_event_types.sgml; do printf "%-26s %s\n" "$F" "$(test -f $F && echo present || echo ABSENT)"; done
version.sgml               ABSENT
features-supported.sgml    ABSENT
features-unsupported.sgml  ABSENT
errcodes-table.sgml        ABSENT
keywords-table.sgml        ABSENT
targets-meson.sgml         ABSENT
wait_event_types.sgml      ABSENT
```

Seven files absent, and the manual will not validate without them because
`postgres.sgml` includes two of them by name and nine others are linked to.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && wc -l generate-errcodes-table.pl generate-keywords-table.pl generate-targets-meson.pl mk_feature_tables.pl | expand -t 8
  59 generate-errcodes-table.pl
 139 generate-keywords-table.pl
  63 generate-targets-meson.pl
  77 mk_feature_tables.pl
 338 total
```

Four Perl programs, three hundred and thirty eight lines together, and they
write six of those seven files.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && wc -l ../../../src/include/parser/kwlist.h ../../../src/backend/utils/errcodes.txt ../../../src/backend/utils/activity/wait_event_names.txt ../../../src/backend/catalog/sql_features.txt | expand -t 8 && printf "keyword lists for the standard: %s\n" "$(ls keywords | grep -c '')" && ls keywords | paste -sd" " - | fold -w 76
   521 ../../../src/include/parser/kwlist.h
   501 ../../../src/backend/utils/errcodes.txt
   431 ../../../src/backend/utils/activity/wait_event_names.txt
   755 ../../../src/backend/catalog/sql_features.txt
  2208 total
keyword lists for the standard: 14
sql1992-nonreserved.txt sql1992-reserved.txt sql2016-02-nonreserved.txt sql2
016-02-reserved.txt sql2016-09-nonreserved.txt sql2016-09-reserved.txt sql20
16-14-nonreserved.txt sql2016-14-reserved.txt sql2023-02-nonreserved.txt sql
2023-02-reserved.txt sql2023-09-nonreserved.txt sql2023-09-reserved.txt sql2
023-14-nonreserved.txt sql2023-14-reserved.txt
```

And these are their inputs. `kwlist.h` is the keyword list the parser uses, five
hundred and twenty one lines, and the keywords chapter of the manual is
generated from it - so the manual cannot disagree with the parser about what a
reserved word is. `errcodes.txt` is the error code list, and appendix A is
generated from it, so the manual cannot disagree with the server about what
`23505` means. `wait_event_names.txt` generates both the C enum and the wait
event tables in the monitoring chapter. `sql_features.txt` is the conformance
list and generates the two feature tables in appendix D.

The fourteen files under `keywords` are the standard's own reserved word lists,
one per edition and per category, 1992 through 2023. The keyword table in the
manual has a column per edition, and those columns come from these files.

That is the real reason this project's documentation build needs Perl, and it
is a design decision rather than an accident. Any table in the manual that
restates a fact the code already holds is generated from the code's own copy of
that fact.

## What the manual says you need

The documentation chapter of the manual - `docguide.sgml` - is the manual
documenting its own build. It opens with the tool list.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && sed -n "75,100p" docguide.sgml | sed "s/<[^>]*>//g" | grep -v "^ *$" | sed "s/^ *//" | fold -w 76 | sed -E "s/[[:space:]]+$//"
The following tools are used to process the documentation.  Some
might be optional, as noted.
DocBook DTD
This is the definition of DocBook itself.  We currently use version
4.5; you cannot use later or earlier versions.  You need
the XML variant of the DocBook DTD, not
the SGML variant.
DocBook XSL Stylesheets
These contain the processing instructions for converting the
DocBook sources to other formats, such as
HTML.
```

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && sed -n "100,122p" docguide.sgml | sed "s/<[^>]*>//g" | grep -v "^ *$" | sed "s/^ *//" | fold -w 76 | sed -E "s/[[:space:]]+$//"
The minimum required version is currently 1.77.0, but it is recommended
to use the latest available version for best results.
Libxml2 for xmllint
This library and the xmllint tool it contains are
used for processing XML.  Many developers will already
have Libxml2 installed, because it is also
used when building the PostgreSQL code.  Note, however,
that xmllint might need to be installed from a
separate subpackage.
```

Three things, and the first is the one that catches people out. The DocBook DTD
is pinned to version 4.5 and you cannot use a later or an earlier one, and it
must be the XML variant rather than the SGML variant, even though every file in
this directory is still named `.sgml`. The stylesheets need to be 1.77.0 or
newer. And `xmllint` comes from Libxml2, which most developers already have
because the server links it - but, as the manual says, the `xmllint` binary is
often in a separate subpackage from the library.

## Detection by configure

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && sed -n "238,262p" docguide.sgml | sed "s/<[^>]*>//g" | grep -v "^ *$" | sed "s/^ *//" | fold -w 76 | sed -E "s/[[:space:]]+$//"
Before you can build the documentation you need to run the
configure script, as you would when building
the PostgreSQL programs themselves.
Check the output near the end of the run; it should look something
like this:
checking for xmllint... xmllint
checking for xsltproc... xsltproc
checking for fop... fop
checking for dbtoepub... dbtoepub
If xmllint or xsltproc is not
found, you will not be able to build any of the documentation.
fop is only needed to build the documentation in
PDF format.
dbtoepub is only needed to build the documentation
in EPUB format.
If necessary, you can tell configure where to find
these programs, for example
./configure ... XMLLINT=/opt/local/bin/xmllint ...
```

Read that paragraph against what we are about to run. The manual's own example
output has all four tools found. It states the consequence plainly: without
`xmllint` or `xsltproc` you cannot build any of the documentation; `fop` is
only for PDF; `dbtoepub` is only for EPUB. And it shows the escape hatch, which
is passing the path on the `configure` line.

## What this node has

```console runnable
$ for P in xmllint xsltproc fop dbtoepub dblatex docbook2man pandoc; do printf "%-14s %s\n" "$P" "$(command -v $P || echo MISSING)"; done
xmllint        MISSING
xsltproc       MISSING
fop            MISSING
dbtoepub       MISSING
dblatex        MISSING
docbook2man    MISSING
pandoc         MISSING
```

Seven for seven absent. Not `xmllint`, not `xsltproc`, and not any of the
alternative toolchains either.

```console runnable
$ for D in /usr/share/xml/docbook /usr/share/sgml; do printf "%-24s %s\n" "$D" "$(test -d $D && echo present || echo ABSENT)"; done && printf "docbook dtd files on this node: %s  xsl stylesheet directories: %s\n" "$(find /usr/share /etc/xml -name "docbookx.dtd" 2> /dev/null | grep -c '')" "$(ls -d /usr/share/xml/docbook/stylesheet/* 2> /dev/null | grep -c '')" && dpkg -l 2> /dev/null | awk "/libxml2|libxslt|docbook/ {print \$2}" | paste -sd" " -
/usr/share/xml/docbook   ABSENT
/usr/share/sgml          ABSENT
docbook dtd files on this node: 0  xsl stylesheet directories: 0
libxml2-16:arm64 libxml2-dev:arm64 libxslt1.1:arm64
```

Nor the data the tools would need. No DocBook directory, no SGML directory, no
`docbookx.dtd` anywhere on the node, no stylesheet directory. And the three
packages that are installed say exactly what happened: `libxml2-16`,
`libxml2-dev` and `libxslt1.1` are the libraries, which the server and the
build link against. The command line tools built on top of them,
`libxml2-utils` and `xsltproc`, are separate packages and are not here. That is
the manual's warning about a separate subpackage, observed.

So this node cannot build the manual. Which means the rest of the lesson is
about what `make` does anyway, what the project checks without any tools at
all, and the built manual that is already installed.

## Our own configure

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6 && ./configure > /home/learner/lab/dg/conf.log 2>&1; printf "[exit %s]  checking lines %s\n" "$?" "$(grep -c '^checking' /home/learner/lab/dg/conf.log)" && grep -E "^checking for (xmllint|xsltproc|fop|dbtoepub)" /home/learner/lab/dg/conf.log
[exit 0]  checking lines 320
checking for xmllint... no
checking for xsltproc... no
checking for fop... no
checking for dbtoepub... no
```

Three hundred and twenty checks and the four that matter all answer `no`, and
the exit status is nought. That is the first thing worth taking away: unlike
`--enable-tap-tests` in the previous lesson, a missing documentation tool does
not make `configure` fail. It records the absence and carries on, because the
default build does not build the manual.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6 && grep -E "^(XMLLINT|XSLTPROC|FOP|DBTOEPUB|missing)" src/Makefile.global | expand -t 8 | cut -c1-74 | sed -E "s/[[:space:]]+$//"
missing         = $(SHELL) $(top_srcdir)/config/missing
DBTOEPUB        =
FOP                             =
XMLLINT                 =
XSLTPROC                =
```

Here is how the absence is recorded. Four variables, all empty, and one more
that is not empty - `missing`, which points at a script in `config`.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && grep -nE "ifdef (XMLLINT|XSLTPROC)" -A3 Makefile | expand -t 8 | cut -c1-74
43:ifdef XMLLINT
44-XMLLINT := $(XMLLINT) --nonet
45-else
46-XMLLINT = $(missing) xmllint
--
49:ifdef XSLTPROC
50-XSLTPROC := $(XSLTPROC) --nonet
51-else
52-XSLTPROC = $(missing) xsltproc
```

And this is the mechanism, ten lines of the documentation makefile. If the
variable is set, use it and add `--nonet`, which stops the tool fetching the
DTD over the network. If it is not set, define the variable as
`$(missing) xmllint`. So a recipe that invokes `$(XMLLINT)` always has
something to invoke, and on a machine without the tool what it invokes is a
script whose whole job is to explain itself.

## make html

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && make html > /home/learner/lab/dg/html.log 2>&1; printf "[exit %s]  lines %s\n" "$?" "$(grep -c '' /home/learner/lab/dg/html.log)"
[exit 2]  lines 15
```

Exit 2 after fifteen lines.

```console runnable
$ cd /home/learner/lab/dg && cat html.log | expand -t 8 | fold -w 92
{ \
  echo "<!ENTITY version \"18.6\">"; \
  echo "<!ENTITY majorversion \"18\">"; \
} > version.sgml
'/usr/bin/perl' ./mk_feature_tables.pl YES ../../../src/backend/catalog/sql_feature_packages
.txt ../../../src/backend/catalog/sql_features.txt > features-supported.sgml
'/usr/bin/perl' ./mk_feature_tables.pl NO ../../../src/backend/catalog/sql_feature_packages.
txt ../../../src/backend/catalog/sql_features.txt > features-unsupported.sgml
'/usr/bin/perl' ./generate-errcodes-table.pl ../../../src/backend/utils/errcodes.txt > errco
des-table.sgml
'/usr/bin/perl' ./generate-keywords-table.pl . > keywords-table.sgml
'/usr/bin/perl' ./generate-targets-meson.pl targets-meson.txt generate-targets-meson.pl > ta
rgets-meson.sgml
'/usr/bin/perl' ../../../src/backend/utils/activity/generate-wait_event_types.pl --docs ../.
./../src/backend/utils/activity/wait_event_names.txt
/bin/sh ../../../config/missing xmllint --path . --path . --output postgres-full.xml --noent
 --valid postgres.sgml
***
ERROR: `xmllint' is missing on your system.
***
make: *** [Makefile:72: postgres-full.xml] Error 1
```

Those fifteen lines are the lesson. Read them in order.

The first four write `version.sgml` with two entity declarations, using `echo`
rather than a generator because the version is already in a makefile variable.
Then `mk_feature_tables.pl` runs twice, once with `YES` and once with `NO`, to
produce the supported and unsupported feature tables out of
`sql_feature_packages.txt` and `sql_features.txt`. Then
`generate-errcodes-table.pl` reads `errcodes.txt`. Then
`generate-keywords-table.pl` reads this directory, meaning `keywords` and
`kwlist.h`. Then `generate-targets-meson.pl` reads `targets-meson.txt`. Then
`generate-wait_event_types.pl --docs` runs out of
`src/backend/utils/activity`, which is the one generator that is not in the doc
directory at all, because the same script also generates C code for the server.

Six generators, all of them Perl, all of them done. And then the first command
that needs a real tool fails.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6 && wc -l config/missing | expand -t 8 && sed -n "1,12p" config/missing | expand -t 8
54 config/missing
#! /bin/sh

# config/missing

# This is *not* the GNU `missing' script, although it is similar in
# concept. You can call it from the makefiles to get consistent
# behavior when certain utility programs are missing.

case $1 in
    flex|bison)
        # `missing flex|bison <input> <output>'
        input=$2
```

`config/missing` is fifty four lines and its own comment says it is not the GNU
`missing` script although it is similar in concept. It takes the tool name as
its first argument and has a case branch per tool.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6 && sed -n "/^    \*)/,/esac/p" config/missing | expand -t 8 | sed -E "s/[[:space:]]+$//"
    *)
        # `missing something-or-other'
        echo "\
***
ERROR: \`$1' is missing on your system.
***" >&2
        exit 1
        ;;
esac
```

The default branch is what we got, and the message is four lines because three
of them are the box around it. The exit status is 1, `make` reports which
target failed - `postgres-full.xml` at line 72 of the makefile - and stops.

`postgres-full.xml` is worth understanding. The first thing the documentation
build does is run `xmllint --noent --valid` over `postgres.sgml` to produce one
file with every entity expanded and the whole document validated against the
DTD. Every other output - HTML, `man`, PDF, EPUB - is an XSLT transform of that
one file. So `xmllint` is not optional for any format, which is exactly what
the manual said.

## What it made before it stopped

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && for F in version.sgml features-supported.sgml features-unsupported.sgml errcodes-table.sgml keywords-table.sgml targets-meson.sgml wait_event_types.sgml; do printf "%-26s %6s lines\n" "$F" "$(grep -c '' $F 2> /dev/null)"; done
version.sgml                    2 lines
features-supported.sgml      2756 lines
features-unsupported.sgml    1778 lines
errcodes-table.sgml          1526 lines
keywords-table.sgml          5932 lines
targets-meson.sgml            275 lines
wait_event_types.sgml        1231 lines
```

Six of the seven absent files are now present, and `wait_event_types.sgml` was
written by the generator that lives under `src`.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && cat version.sgml && head -10 keywords-table.sgml | expand -t 4 | cut -c1-74
<!ENTITY version "18.6">
<!ENTITY majorversion "18">
<!-- autogenerated, do not edit -->
<table id="keywords-table">
 <title><acronym>SQL</acronym> Key Words</title>

 <tgroup cols="5">
  <colspec colname="col1" colwidth="5*"/>
  <colspec colname="col2" colwidth="3*"/>
  <colspec colname="col3" colwidth="2*"/>
  <colspec colname="col4" colwidth="2*"/>
  <colspec colname="col5" colwidth="2*"/>
```

`version.sgml` is the two lines that `postgres.sgml` pulled in by parameter
entity, and `keywords-table.sgml` is five thousand nine hundred lines
beginning with a comment that says autogenerated, do not edit. Its id is
`keywords-table`, which was one of the eleven dangling links.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && head -8 errcodes-table.sgml | expand -t 4 | fold -w 76 | sed -E "s/[[:space:]]+$//"
<!-- autogenerated from src/backend/utils/errcodes.txt, do not edit -->


<row>
<entry spanname="span12"><emphasis role="bold">Class 00 &mdash; Successful C
ompletion</emphasis></entry>
</row>

<row>
```

And `errcodes-table.sgml` names its own input in its first line. Appendix A of
the manual is a rendering of `src/backend/utils/errcodes.txt`, and every error
code you have looked up in this course came from that file by this route.

## The link graph now

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && cat *.sgml ref/*.sgml > /home/learner/lab/dg/w/all2.sgml && grep -ohE 'id="[^"]+"' /home/learner/lab/dg/w/all2.sgml | sed "s/id=\"//; s/\"//" | sort -u > /home/learner/lab/dg/w/ids2.txt && grep -ohE 'linkend="[^"]+"' /home/learner/lab/dg/w/all2.sgml | sed "s/linkend=\"//; s/\"//" | sort -u > /home/learner/lab/dg/w/links2.txt && printf "files %s  lines %s  ids %s  linkends %s  dangling %s\n" "$(ls *.sgml ref/*.sgml | grep -c '')" "$(grep -c '' /home/learner/lab/dg/w/all2.sgml)" "$(grep -c '' /home/learner/lab/dg/w/ids2.txt)" "$(grep -c '' /home/learner/lab/dg/w/links2.txt)" "$(comm -13 /home/learner/lab/dg/w/ids2.txt /home/learner/lab/dg/w/links2.txt | grep -c '')" && comm -13 /home/learner/lab/dg/w/idsu.txt /home/learner/lab/dg/w/ids2.txt | paste -sd" " - | fold -w 76
files 396  lines 349472  ids 5163  linkends 2166  dangling 0
keywords-table meson-target-all meson-target-alldocs meson-target-backend me
son-target-bin meson-target-clean meson-target-contrib meson-target-doc-src-
sgml-postgres-A4.pdf meson-target-doc-src-sgml-postgres-US.pdf meson-target-
doc-src-sgml-postgres.html meson-target-docs meson-target-expand-dat-files m
eson-target-help meson-target-html meson-target-install meson-target-install
-docs meson-target-install-html meson-target-install-man meson-target-instal
l-quiet meson-target-install-world meson-target-man meson-target-pl meson-ta
rget-reformat-dat-files meson-target-test meson-target-uninstall meson-targe
t-update-unicode meson-target-world targets-meson-code targets-meson-develop
er targets-meson-documentation targets-meson-installation targets-meson-othe
r wait-event-activity-table wait-event-bufferpin-table wait-event-client-tab
le wait-event-extension-table wait-event-io-table wait-event-ipc-table wait-
event-lock-table wait-event-lwlock-table wait-event-timeout-table
```

Three hundred and ninety six files instead of three hundred and eighty nine,
thirteen thousand five hundred more lines, and the number that matters: forty
one new ids and zero dangling links.

The forty one are all accounted for. One is `keywords-table`. Nine are the
`wait-event-*-table` ids. Five are `targets-meson-*` section ids and twenty six
are `meson-target-*` ids, one per build target, which is what
`generate-targets-meson.pl` produces - a manual section that lists every
target the meson build offers, generated from the build definition so the two
cannot drift apart.

Eleven of those forty one were the eleven dangling links, and now there are
none. That is the cleanest possible demonstration of where the line between
source and build product falls in this tree: a pristine manual is incomplete by
exactly eleven links, and six Perl scripts complete it.

## The other two targets, and the check

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && make man > /home/learner/lab/dg/man.log 2>&1; printf "[exit %s]\n" "$?" && cat /home/learner/lab/dg/man.log | expand -t 8 | fold -w 92
[exit 2]
/bin/sh ../../../config/missing xmllint --path . --path . --output postgres-full.xml --noent
 --valid postgres.sgml
***
ERROR: `xmllint' is missing on your system.
***
make: *** [Makefile:72: postgres-full.xml] Error 1
```

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && make check > /home/learner/lab/dg/check.log 2>&1; printf "[exit %s]\n" "$?" && cat /home/learner/lab/dg/check.log | expand -t 8 | fold -w 92
[exit 2]
/bin/sh ../../../config/missing xmllint --path . --path . --noout --valid postgres.sgml
***
ERROR: `xmllint' is missing on your system.
***
make: *** [Makefile:204: check] Error 1
```

`make man` stops at the same place for the same reason, because it needs the
same `postgres-full.xml`. `make check` stops at a different line with a
different `xmllint` invocation - `--noout --valid`, no output file - because
checking the manual means validating it against the DTD and throwing the result
away.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && grep -n "^check:" Makefile | expand -t 8
203:check: postgres.sgml $(ALL_SGML) check-tabs check-nbsp
```

And this is the `check` target. Three prerequisites and two more targets, and
those two are the interesting ones, because they are the only part of the
documentation build that needs no tools whatsoever.

## The two checks that need nothing

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && sed -n "/^# tabs are harmless/,/^check-nbsp:/p" Makefile | expand -t 8 | fold -w 92
# tabs are harmless, but it is best to avoid them in SGML files
check-tabs:
        @( ! grep '     ' $(wildcard $(srcdir)/*.sgml $(srcdir)/ref/*.sgml $(srcdir)/*.xsl) 
) || \
        (echo "Tabs appear in SGML/XML files" 1>&2;  exit 1)

# Non-breaking spaces are harmless, but it is best to avoid them in SGML files.
# Use perl command because non-GNU grep or sed could not have hex escape sequence.
check-nbsp:
```

Two project rules, enforced by `grep`. No tab characters in the SGML or the XSL
files, and no non-breaking spaces. The second recipe's comment is a small
lesson in portability by itself: it uses Perl rather than `grep` or `sed`
because a non-GNU `grep` cannot be relied on to understand a hex escape.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && make check-tabs > /home/learner/lab/dg/tabs.log 2>&1; printf "check-tabs [exit %s] output lines %s\n" "$?" "$(grep -c '' /home/learner/lab/dg/tabs.log)" && make check-nbsp > /home/learner/lab/dg/nbsp.log 2>&1; printf "check-nbsp [exit %s] output lines %s\n" "$?" "$(grep -c '' /home/learner/lab/dg/nbsp.log)"
check-tabs [exit 0] output lines 0
check-nbsp [exit 0] output lines 0
```

Both pass, with no output, on a machine with no documentation tools at all.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && printf "tabs in the sgml %s  non-breaking spaces %s\n" "$(grep -lP "\t" *.sgml ref/*.sgml 2> /dev/null | grep -c '')" "$(grep -lP "\xC2\xA0" *.sgml ref/*.sgml 2> /dev/null | grep -c '')"
tabs in the sgml 0  non-breaking spaces 0
```

Which we can confirm from the other side: no file in the manual holds a tab and
no file holds a non-breaking space. Those two rules have been held across
three hundred and eighty nine files, and the way they are held is that the
check is part of `make check` and nobody has to remember it.

## Every target in the makefile

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && grep -nE "^(all|html|man|check|epub|install|uninstall|clean|distclean|postgres\.txt|postgres\.pdf)" Makefile | expand -t 8 | cut -c1-74
17:html:
19:all: html man
79:man: man-stamp
81:man-stamp: stylesheet-man.xsl postgres-full.xml
127:html: html-stamp
129:html-stamp: stylesheet.xsl postgres-full.xml $(ALL_IMAGES)
138:postgres.txt: postgres.html
146:postgres.pdf pdf:
171:epub: postgres.epub
203:check: postgres.sgml $(ALL_SGML) check-tabs check-nbsp
211:install: install-html install-man
213:installdirs:
217:uninstall:
223:install-html: html installdirs
229:install-man: man installdirs
238:install-man:
246:man: fixed-man-stamp
254:install-man:
257:clean: clean-man
259:clean-man:
265:check-tabs:
271:check-nbsp:
286:clean:
299:distclean: clean
```

Twenty four matching lines and several names appear more than once, which is
the first thing to explain. `html` is at line 17 and again at 127, `man` at 79
and 246, `install-man` three times, `clean` twice. The makefile is written with
conditionals, so a target is defined once per branch and which definition you
get depends on a variable.

The outputs are `html`, `man`, `postgres.txt`, `postgres.pdf` and `epub`, and
`all` is `html man` - so a plain `make all` in this directory builds the HTML
and the `man` pages and nothing else. PDF and EPUB are opt in, which matches
their tools being optional.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && sed -n "/^## Install html/,/^install-man:/p" Makefile | expand -t 8 | cut -c1-90
## Install html

install-html: html installdirs
        cp -R html '$(DESTDIR)$(htmldir)'


## Install man

install-man: man installdirs
```

Installing the HTML is one line: copy the directory. There is nothing clever to
do, because the HTML build already produced a directory of finished files.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && grep -n "sqlmansect" Makefile | head -6 | expand -t 8 | cut -c1-90
214:    $(MKDIR_P) '$(DESTDIR)$(htmldir)'/html $(addprefix '$(DESTDIR)$(mandir)'/man, 1 3 
218:    rm -f '$(DESTDIR)$(htmldir)/html/'* $(addprefix  '$(DESTDIR)$(mandir)'/man, 1/* 3/
231:sqlmansect ?= 7
232:sqlmansectnum = $(shell expr X'$(sqlmansect)' : X'\([0-9]\)')
237:ifeq ($(sqlmansectnum),7)
241:else # sqlmansectnum != 7
```

And this is the conditional that made `man` appear twice. `sqlmansect`
defaults to 7, and if it is 7 the plain `man` target is used; if a packager
sets it to something else, a second definition rewrites every page's section
on the way through. That is why `SELECT` is in section 7 on this system and why
somebody could reasonably ship it in section 5 or 1 instead.

## The stylesheets

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && wc -l *.xsl | expand -t 8
  134 stylesheet-common.xsl
  419 stylesheet-fo.xsl
  677 stylesheet-html-common.xsl
   24 stylesheet-html-nochunk.xsl
  226 stylesheet-man.xsl
  100 stylesheet-speedup-common.xsl
  345 stylesheet-speedup-xhtml.xsl
   97 stylesheet-text.xsl
  325 stylesheet.xsl
 2347 total
```

Two thousand three hundred and forty seven lines of XSL, which is the project's
own rendering layer on top of the DocBook stylesheets. One per output - `fo`
for PDF, `man`, `text` - plus the common ones and two called `speedup`, which
exist because the stock DocBook stylesheets are slow on a book this size and
the project reimplemented the hot parts.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && head -12 stylesheet.xsl | expand -t 4 | cut -c1-86 | sed -E "s/[[:space:]]+$//"
<?xml version='1.0'?>
<xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                version='1.0'
                xmlns="http://www.w3.org/1999/xhtml">

<xsl:import href="http://docbook.sourceforge.net/release/xsl/current/xhtml/chunk.xsl"/
<xsl:include href="stylesheet-common.xsl" />
<xsl:include href="stylesheet-html-common.xsl" />
<xsl:include href="stylesheet-speedup-xhtml.xsl" />


<!-- Parameters -->
```

The first line of the HTML stylesheet is the import that explains the missing
tool. `http://docbook.sourceforge.net/release/xsl/current/xhtml/chunk.xsl` is
not fetched over the network at build time - the DocBook XSL package installs a
catalogue that maps that URL to a local file, which is why the build needs the
stylesheets installed and why `--nonet` is safe to pass.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && grep -n "use.id.as.filename\|chunk.first.sections\|html.ext" stylesheet.xsl stylesheet-html-common.xsl | head -5 | expand -t 8 | cut -c1-86
stylesheet.xsl:14:<xsl:param name="use.id.as.filename" select="'1'"></xsl:param>
stylesheet.xsl:16:<xsl:param name="chunk.first.sections" select="1"/>
stylesheet.xsl:303:                      <xsl:value-of select="$html.ext"/>
```

Three parameters and the first is the one with consequences.
`use.id.as.filename` is 1, so every chunk of the HTML manual is named after the
id of the element it renders.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && grep -n "id=\"sql-select\"" ref/select.sgml && grep -n "id=\"sql-createtable\"" ref/create_table.sgml && grep -n "id=\"functions-string\"" func.sgml | head -1
6:<refentry id="sql-select">
6:<refentry id="sql-createtable">
2455:  <sect1 id="functions-string">
```

Which closes the loop on ids. `<refentry id="sql-select">` becomes
`sql-select.html`. `<refentry id="sql-createtable">` becomes
`sql-createtable.html`. `<sect1 id="functions-string">` becomes
`functions-string.html`. Every URL you have ever pasted from the PostgreSQL
manual is an id in one of these files, which is why ids are effectively a public
interface and why renaming one is not a cosmetic change.

## The man pages this node has

Nothing here can build the manual. But a build of these files is installed,
because the packager had the tools.

```console runnable
$ for Z in 1 3 7; do printf "man%s  %s pages\n" "$Z" "$(ls /usr/share/postgresql/18/man/man$Z 2> /dev/null | grep -c '')"; done; printf "total %s\n" "$(find /usr/share/postgresql/18/man -name "*.gz" | grep -c '')"
man1  35 pages
man3  0 pages
man7  185 pages
total 220
```

Two hundred and twenty pages in the versioned directory. Thirty five in section
1, none at all in section 3, and a hundred and eighty five in section 7.

```console runnable
$ ls /usr/share/postgresql/18/man/man1 | head -4 | paste -sd" " - && ls /usr/share/postgresql/18/man/man7 | head -4 | paste -sd" " - && printf "which package owns them: %s and %s\n" "$(dpkg -S /usr/share/postgresql/18/man/man1/psql.1.gz 2> /dev/null | cut -d: -f1)" "$(dpkg -S /usr/share/postgresql/18/man/man1/initdb.1.gz 2> /dev/null | cut -d: -f1)"
clusterdb.1.gz createdb.1.gz createuser.1.gz dropdb.1.gz
ABORT.7.gz ALTER_AGGREGATE.7.gz ALTER_COLLATION.7.gz ALTER_CONVERSION.7.gz
which package owns them: postgresql-client-18 and postgresql-18
```

They come from two packages, split the way the programs are:
`postgresql-client-18` ships the pages for the client programs and
`postgresql-18` ships the rest.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && for Z in 1 3 7; do grep -h -B2 "<manvolnum>$Z</manvolnum>" *.sgml ref/*.sgml | grep "<refentrytitle>" | sed "s|.*<refentrytitle>||; s|</refentrytitle>.*||; s|<[^>]*>||g" | sort -u > /home/learner/lab/dg/w/t$Z.txt; if [ "$Z" = 7 ]; then ls /usr/share/postgresql/18/man/man7 2> /dev/null | sed "s|\.7\.gz$||; s|_| |g" | sort -u > /home/learner/lab/dg/w/m$Z.txt; else ls /usr/share/postgresql/18/man/man$Z 2> /dev/null | sed "s|\.$Z\.gz$||" | sort -u > /home/learner/lab/dg/w/m$Z.txt; fi; printf "section %s   in the tree %-4s installed %-4s tree only %-3s installed only %s\n" "$Z" "$(grep -c '' /home/learner/lab/dg/w/t$Z.txt)" "$(grep -c '' /home/learner/lab/dg/w/m$Z.txt)" "$(comm -23 /home/learner/lab/dg/w/t$Z.txt /home/learner/lab/dg/w/m$Z.txt | grep -c '')" "$(comm -13 /home/learner/lab/dg/w/t$Z.txt /home/learner/lab/dg/w/m$Z.txt | grep -c '')"; done
section 1   in the tree 38   installed 35   tree only 3   installed only 0
section 3   in the tree 72   installed 0    tree only 72  installed only 0
section 7   in the tree 183  installed 185  tree only 0   installed only 2
```

Now compare the tree with the installation, section by section. The tree has
thirty eight section 1 titles and thirty five are installed. The tree has
seventy two section 3 titles and none are installed. The tree has a hundred and
eighty three section 7 titles and a hundred and eighty five are installed - two
more than exist in the source.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && printf "section 1, in the tree and not installed: %s\n" "$(comm -23 /home/learner/lab/dg/w/t1.txt /home/learner/lab/dg/w/m1.txt | paste -sd" " -)" && printf "section 7, installed and not a page of its own: %s\n" "$(comm -13 /home/learner/lab/dg/w/t7.txt /home/learner/lab/dg/w/m7.txt | paste -sd" " -)" && printf "section 3, three of the seventy two: %s\n" "$(head -3 /home/learner/lab/dg/w/t3.txt | paste -sd" " -)"
section 1, in the tree and not installed: ecpg ld pg_config
section 7, installed and not a page of its own: TABLE WITH
section 3, three of the seventy two: SPI_commit SPI_connect SPI_copytuple
```

Three differences, three different reasons, and all three are worth having.

## Why the three counts differ

```console runnable
$ printf "ecpg program %s  its man page %s\n" "$(command -v ecpg || echo MISSING)" "$(man -w ecpg 2> /dev/null || echo MISSING)" && printf "pg_config program %s  its man page %s\n" "$(command -v pg_config)" "$(man -w pg_config 2> /dev/null || echo MISSING)" && printf "the package that owns that page: %s\n" "$(dpkg -S /usr/share/man/man1/pg_config.1.gz 2> /dev/null | cut -d: -f1)" && printf "section 3 pages installed anywhere: %s\n" "$(find /usr/share -name "SPI_connect.3*" 2> /dev/null | grep -c '')"
ecpg program MISSING  its man page MISSING
pg_config program /usr/bin/pg_config  its man page /usr/share/man/man1/pg_config.1.gz
the package that owns that page: libpq-dev
section 3 pages installed anywhere: 0
```

Section 1, three titles in the tree and not in the versioned directory. `ecpg`
is the embedded SQL preprocessor, which the lesson on building measured as
absent from this node, so its page is absent for the same packaging reason as
the program. `pg_config` is on this node and so is its page - but the page is
installed by `libpq-dev` into `/usr/share/man/man1` rather than into the
versioned directory, because `pg_config` is not versioned. And `ld` is not a
PostgreSQL page at all. It appears in my extraction because the installation
chapter cites the system linker's own `man` page with a `citerefentry`, which
carries a `refentrytitle` and a `manvolnum` exactly like a page header does.
That is the manual's four `citerefentry` elements showing up as a false
positive, and the honest thing to do with it is name it rather than quietly
filter it out.

Section 3 is simpler. Seventy two SPI function pages in the tree, nought
installed anywhere on this node - not under the versioned directory and not
under `/usr/share/man` either. They are built from the same file as everything
else; the packager chose not to ship them.

```console runnable
$ ls -l /usr/share/postgresql/18/man/man7/TABLE.7.gz /usr/share/postgresql/18/man/man7/WITH.7.gz /usr/share/postgresql/18/man/man7/SELECT.7.gz | awk "{print \$5, \$9}" && echo "the whole of TABLE.7:" && zcat /usr/share/postgresql/18/man/man7/TABLE.7.gz
20327 /usr/share/postgresql/18/man/man7/SELECT.7.gz
38 /usr/share/postgresql/18/man/man7/TABLE.7.gz
38 /usr/share/postgresql/18/man/man7/WITH.7.gz
the whole of TABLE.7:
.so man7/SELECT.7
```

And section 7 is the interesting direction, two pages more than the source has.
`SELECT.7` is twenty thousand bytes. `TABLE.7` and `WITH.7` are thirty eight
bytes each, and the whole of `TABLE.7` is one line: `.so man7/SELECT.7`, which
is the troff include directive. Reading `man 7 TABLE` reads `SELECT.7`.

```console runnable
$ cd /usr/share/postgresql/18/man && for Z in 1 7; do N=""; C=0; for F in man$Z/*.gz; do if [ "$(zcat $F | grep -c '')" = 1 ]; then C=$((C+1)); N="$N $(basename $F .gz)"; fi; done; printf "section %s   one line pages %s:%s\n" "$Z" "$C" "$N"; done
section 1   one line pages 0:
section 7   one line pages 2: TABLE.7 WITH.7
```

Exactly two installed pages are a single line, and they are those two.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && sed -n "/<refnamediv>/,/<\/refnamediv>/p" ref/select.sgml | expand -t 4 && printf "refname elements %s  refentry elements %s\n" "$(grep -oh '<refname>' *.sgml ref/*.sgml | grep -c '')" "$(grep -ohE '<refentry[ >]' *.sgml ref/*.sgml | grep -c '')"
 <refnamediv>
  <refname>SELECT</refname>
  <refname>TABLE</refname>
  <refname>WITH</refname>
  <refpurpose>retrieve rows from a table or view</refpurpose>
 </refnamediv>
refname elements 314  refentry elements 309
```

Which is where the three hundred and fourteen names over three hundred and nine
pages come back. `select.sgml` carries three `refname` elements, the stylesheet
emits one real page for the first and a one-line stub per extra name, and the
installed count is a hundred and eighty three plus two. The arithmetic closes,
and the mechanism is a convention from troff that predates all of this by about
forty years.

## One page, rendered and in source

```console runnable
$ MANWIDTH=76 man psql 2> /dev/null | sed -n "1,14p" | expand -t 8 | sed -E "s/[[:space:]]+$//"
PSQL(1)                PostgreSQL 18.6 Documentation                PSQL(1)

NAME
       psql - PostgreSQL interactive terminal

SYNOPSIS

       psql [option...] [dbname [username]]

DESCRIPTION
       psql is a terminal-based front-end to PostgreSQL. It enables you to
       type in queries interactively, issue them to PostgreSQL, and see the
       query results. Alternatively, input can be from a file or from
       command line arguments. In addition, psql provides a number of
```

That is the `man` page for `psql` on this node, and it is worth looking at the
header line rather than the content. `PSQL(1)` on both sides and
`PostgreSQL 18.6 Documentation` in the middle: the left and right come from
`refentrytitle` and `manvolnum`, the centre from the stylesheet's own
parameter.

```console runnable
$ zcat /usr/share/postgresql/18/man/man1/psql.1.gz | head -10 | expand -t 8 | cut -c1-86 && printf "troff lines: psql %s  SELECT %s\n" "$(zcat /usr/share/postgresql/18/man/man1/psql.1.gz | grep -c '')" "$(zcat /usr/share/postgresql/18/man/man7/SELECT.7.gz | grep -c '')"
'\" t
.\"     Title: psql
.\"    Author: The PostgreSQL Global Development Group
.\" Generator: DocBook XSL Stylesheets vsnapshot <http://docbook.sf.net/>
.\"      Date: 2026
.\"    Manual: PostgreSQL 18.6 Documentation
.\"    Source: PostgreSQL 18.6
.\"  Language: English
.\"
.TH "PSQL" "1" "2026" "PostgreSQL 18.6" "PostgreSQL 18.6 Documentation"
troff lines: psql 5015  SELECT 2538
```

The troff source says where it came from. `Author: The PostgreSQL Global
Development Group`, and `Generator: DocBook XSL Stylesheets vsnapshot`. That
line is the proof that this page was produced by the toolchain this lesson
cannot run, out of the files this lesson has been reading. Five thousand lines
of troff for `psql`, two and a half thousand for `SELECT`.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && sed -n "10,24p" ref/psql-ref.sgml | expand -t 4 | cut -c1-74 | sed -E "s/[[:space:]]+$//"

  <refmeta>
    <refentrytitle><application>psql</application></refentrytitle>
    <manvolnum>1</manvolnum>
    <refmiscinfo>Application</refmiscinfo>
  </refmeta>

  <refnamediv>
    <refname><application>psql</application></refname>
    <refpurpose>
      <productname>PostgreSQL</productname> interactive terminal
    </refpurpose>
  </refnamediv>

 <refsynopsisdiv>
```

And here is the source of that header. Fifteen lines of `psql-ref.sgml`:
`refentrytitle`, with `<application>` markup inside it, `manvolnum` 1,
`refmiscinfo` Application, then the `refnamediv`. The `man` page's NAME section,
`psql - PostgreSQL interactive terminal`, is that `refname` and that
`refpurpose` joined by a dash, which is the rule the style guide stated when it
said the NAME section is generated automatically.

```console runnable
$ printf "psql.1 on the manpath: %s\n" "$(ls -l /usr/share/man/man1/psql.1.gz | awk "{print \$9, \$10, \$11}")" && man -w psql
psql.1 on the manpath: /usr/share/man/man1/psql.1.gz -> /etc/alternatives/psql.1.gz
/usr/share/postgresql/18/man/man1/psql.1.gz
```

One more piece of plumbing. `man psql` works without any configuration because
`/usr/share/man/man1/psql.1.gz` is a symlink into `/etc/alternatives`, which
points at the versioned directory. That is the Debian alternatives system, and
it is how a machine with two major versions of PostgreSQL installed decides
whose `psql` page you get.

## The project's own conventions

Two short READMEs in this directory are rules you would otherwise have to learn
by being corrected in review.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && wc -l README.links README.non-ASCII | expand -t 8 && sed -n "41,54p" README.links | expand -t 8 | fold -w 76 | sed -E "s/[[:space:]]+$//"
  54 README.links
  38 README.non-ASCII
  92 total
Guidelines
----------

- For an internal link, if you want to supply text, use <link>, else
  <xref>.

- Specific nouns like GUC variables, SQL commands, and contrib modules
  usually have xreflabels.

- For an external link, use <ulink>, with or without link text.

- xreflabels added to tags prevent the chapter/section for id's from being
  referenced;  only the xreflabel is accessible.  Therefore, use xreflabels
  only when linking is common, and chapter/section information is unneeded.
```

`README.links` is fifty four lines about which linking element to use, and its
guidelines section is the part to remember. If you want to supply the link
text, use `<link>`; otherwise use `<xref>` and let it generate the text.
Specific nouns - GUC variables, SQL commands, contrib modules - usually have
`xreflabel` attributes already. External links are `<ulink>`. And the last
guideline is a real trade-off: adding an `xreflabel` to a target means
cross-references to it can no longer show the chapter and section number, so
you add one only when linking is common and the numbering is not wanted.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && sed -n "6,9p;13,31p" README.non-ASCII | expand -t 8 | fold -w 76 | sed -E "s/[[:space:]]+$//"
Find non-ASCII characters using:

        grep --recursive --color='auto' -P '[\x80-\xFF]' .

We support several output formats:

*  html (supports all Unicode characters)
*  man (supports all Unicode characters)
*  pdf (supports only Latin-1 characters)
*  info

While some output formatting tools support all Unicode characters,
others only support Latin-1 characters.  Specifically, the PDF rendering
engine can only display Latin-1 characters;  non-Latin-1 Unicode
characters are displayed as "###".

Therefore, in the SGML files, we can only use Latin-1 characters.  We
can use UTF8 representations of Latin-1 characters, or HTML entities of
Latin-1 characters, e.g., &Aacute;lvaro.

Do not use UTF numeric character escapes (&#nnn;).

When building the PDF docs, problem characters will appear as warnings.
```

`README.non-ASCII` is thirty eight lines and the argument is better than the
rule. Four output formats, and they do not have the same character repertoire:
HTML and `man` take any Unicode character, the PDF engine takes only Latin-1
and renders anything else as `###`. So the manual is restricted to Latin-1,
either as UTF-8 bytes or as HTML entities, and numeric character escapes are
banned outright. The constraint on the whole manual comes from the weakest of
the four renderers - and note that `check-nbsp`, which we ran earlier, is the
automated half of this rule.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && sed -n "/<title>Documentation Authoring<\/title>/,/<variablelist>/p" docguide.sgml | sed "s/<[^>]*>//g" | grep -v "^ *$" | sed "s/^ *//" | fold -w 76 | sed -E "s/[[:space:]]+$//"
Documentation Authoring
The documentation sources are most conveniently modified with an editor
that has a mode for editing XML, and even more so if it has some awareness
of XML schema languages so that it can know about
DocBook syntax specifically.
Note that for historical reasons the documentation source files are named
with an extension .sgml even though they are now XML
files.  So you might need to adjust your editor configuration to set the
correct mode.
Emacs
nXML Mode, which ships with
Emacs, is the most common mode for editing
XML documents with Emacs.
It will allow you to use Emacs to insert tags
and check markup consistency, and it supports
DocBook out of the box.  Check the <ulink
url="https://www.gnu.org/software/emacs/manual/html_mono/nxml-mode.html">
nXML manual for detailed documentation.
src/tools/editors/emacs.samples contains
recommended settings for this mode.
Style Guide
Reference Pages
Reference pages should follow a standard layout.  This allows
users to find the desired information more quickly, and it also
encourages writers to document all relevant aspects of a command.
Consistency is not only desired among
PostgreSQL reference pages, but also
with reference pages provided by the operating system and other
packages.  Hence the following guidelines have been developed.
They are for the most part consistent with similar guidelines
established by various operating systems.
Reference pages that describe executable commands should contain
the following sections, in this order.  Sections that do not apply
can be omitted.  Additional top-level sections should only be used
in special circumstances; often that information belongs in the
Usage section.
```

The manual's own authoring section adds the editor advice, and buried in it is
the answer to a question you may have had since the first lesson of this
module. The files are named `.sgml` for historical reasons although they are now
XML, and you may need to tell your editor so.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6 && ls src/tools/editors && grep -c "" src/tools/editors/emacs.samples src/tools/editors/vim.samples | expand -t 8
emacs.samples
vim.samples
src/tools/editors/emacs.samples:91
src/tools/editors/vim.samples:17
```

And the project ships editor settings for exactly that, ninety one lines for
Emacs and seventeen for Vim.

## How a change is proposed

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && wc -l problems.sgml | expand -t 8 && sed -n "30,44p" problems.sgml | sed "s/<[^>]*>//g" | grep -v "^ *$" | sed "s/^ *//" | fold -w 76 | sed -E "s/[[:space:]]+$//"
362 problems.sgml
Identifying Bugs
Before you report a bug, please read and re-read the
documentation to verify that you can really do whatever it is you are
trying. If it is not clear from the documentation whether you can do
something or not, please report that too; it is a bug in the documentation.
If it turns out that a program does something different from what the
documentation says, that is a bug. That might include, but is not limited to
,
the following circumstances:
```

`problems.sgml` is the bug reporting appendix, three hundred and sixty two
lines, and this is the sentence that matters for this lesson. If it is not clear
from the documentation whether you can do something, report that too - it is a
bug in the documentation. The manual says so in the manual. A documentation
problem is a bug in this project, not a nice-to-have.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && grep -n "pgsql-bugs\|pgsql-docs" problems.sgml | expand -t 4 | cut -c1-86
299:   <email>pgsql-bugs@lists.postgresql.org</email>.
309:   <email>pgsql-bugs@lists.postgresql.org</email> mailing list.
315:   <literal>pgsql-bugs</literal>.  Security issues can be
340:   is the documentation mailing list <email>pgsql-docs@lists.postgresql.org</email
```

And the addresses are different. Bugs go to `pgsql-bugs`, either through the
web form or to the list. Documentation changes have their own list,
`pgsql-docs`. Security issues go somewhere else again, which the same file
says.

So the route for a documentation change is the route for a code change with one
difference: the patch is a diff against these `.sgml` files, it goes to
`pgsql-docs` rather than `pgsql-bugs`, and - because a documentation patch is
still a patch - it is expected to be a patch, not a description of what should
change.

```console runnable
$ cd /home/learner/lab/dg/postgresql-18.6/doc/src/sgml && printf "commit_baseurl declared in %s and used %s times in the release notes\n" "$(grep -l commit_baseurl postgres.sgml)" "$(grep -c commit_baseurl release-18.sgml)" && grep -n "commit_baseurl" release-18.sgml | head -2 | expand -t 4 | cut -c1-74
commit_baseurl declared in postgres.sgml and used 760 times in the release notes
78:      <ulink url="&commit_baseurl;2a29b607d">&sect;</ulink>
79:      <ulink url="&commit_baseurl;82fd68801">&sect;</ulink>
```

One last detail, and it is the entity we noticed in the internal subset.
`commit_baseurl` is declared once in `postgres.sgml` as
`https://postgr.es/c/`, and it is used seven hundred and sixty times in the
release notes for this one major version. Every entry in the release notes
links to the commit that made the change. That is the project's own practice
made mechanical: the manual is written in the same commit as the code, and the
release notes point back at those commits by hash.

## The other two engines

```console runnable
$ for P in mysql mysqldump mysqladmin sqlite3; do printf "%-12s %s\n" "$P" "$(man -w $P 2> /dev/null || echo MISSING)"; done; printf "man pages installed: postgres %s  mysql %s  sqlite %s\n" "$(find /usr/share/postgresql/18/man /usr/share/man -name "*.gz" 2> /dev/null | grep -c postgres)" "$(ls /usr/share/man/man1 | grep -c '^mysql')" "$(ls /usr/share/man/man1 | grep -c '^sqlite')"
mysql        /usr/share/man/man1/mysql.1.gz
mysqldump    /usr/share/man/man1/mysqldump.1.gz
mysqladmin   /usr/share/man/man1/mysqladmin.1.gz
sqlite3      /usr/share/man/man1/sqlite3.1.gz
man pages installed: postgres 223  mysql 18  sqlite 1
```

All three engines ship `man` pages, and the counts are the whole comparison:
two hundred and twenty three for PostgreSQL, eighteen for MySQL, one for
SQLite. PostgreSQL's number is large because every SQL statement has a
reference page; the other two document their SQL on a website.

```console runnable
$ zcat /usr/share/man/man1/mysql.1.gz | sed -n "2,8p" | expand -t 8 | cut -c1-80
.\"     Title: mysql
.\"    Author: [FIXME: author] [see http://docbook.sf.net/el/author]
.\" Generator: DocBook XSL Stylesheets v1.79.1 <http://docbook.sf.net/>
.\"      Date: 06/24/2026
.\"    Manual: MySQL Database System
.\"    Source: MySQL 8.4
.\"  Language: English
```

MySQL's pages were built with the same toolchain - DocBook XSL Stylesheets,
version 1.79.1 - but look at the author line: `[FIXME: author]`. The DocBook
sources those pages were generated from are not in that engine's source tree;
the pages are generated from documentation kept separately, and the placeholder
survived into the shipped artifact.

```console runnable
$ zcat /usr/share/man/man1/sqlite3.1.gz | sed -n "1,6p" | expand -t 8 | cut -c1-80 && printf "troff lines: mysql %s  sqlite3 %s\n" "$(zcat /usr/share/man/man1/mysql.1.gz | grep -c '')" "$(zcat /usr/share/man/man1/sqlite3.1.gz | grep -c '')"
.\"                                      Hey, EMACS: -*- nroff -*-
.\" First parameter, NAME, should be all caps
.\" Second parameter, SECTION, should be 1-8, maybe w/ subsection
.\" other parameters are allowed: see man(7), man(1)
.TH SQLITE3 1 "Fri Aug 11 23:50:12 CET 2023"
.\" Please adjust this date whenever revising the manpage.
troff lines: mysql 7049  sqlite3 161
```

SQLite's single page was not generated at all. It is hand-written nroff, a
hundred and sixty one lines, and its first line is an Emacs mode comment. That
is consistent with everything the previous lessons found about that engine's
build: no configure step, no generators, one file.

```console runnable
$ printf "mysql documentation source on this node: %s files\n" "$(find /usr/share/mysql* -name "*.xml" -o -name "*.sgml" 2> /dev/null | grep -c '')" && printf "sqlite documentation source on this node: %s files\n" "$(ls /usr/share/doc/sqlite3 2> /dev/null | paste -sd" " -)" && printf "html documentation under /usr/share/doc for the three: %s\n" "$(find /usr/share/doc -name "*.html" 2> /dev/null | grep -c '')"
mysql documentation source on this node: 25 files
sqlite documentation source on this node: changelog.Debian.gz copyright files
html documentation under /usr/share/doc for the three: 27
```

And the last count is the clearest statement of the three positions. MySQL ships
twenty five XML documentation files on this node, SQLite ships a changelog and a
copyright file, and the whole of `/usr/share/doc` holds twenty seven HTML files
for all three put together. The manual that matters for every one of these
engines lives on a website; PostgreSQL is the one of the three that also keeps
it in the tree, versioned with the code, with the build to render it and two
automated checks over its style.

## Clearing up

```console runnable
$ cd /home/learner/lab && rm -rf dg && printf "left in the lab: %s\n" "$(ls | paste -sd' ' -)" && pgrep -c -x postgres
left in the lab: tp
9
```

The whole folder goes: the tree, the copy of the tarball it was unpacked from,
the six generated files, the four logs and the scratch directory. What is left
in the lab is `tp`, which holds the tarball the next lesson reuses, and the
course cluster's nine processes, which were never touched - nothing in this
lesson started a server.

```quiz
id: q-dg-dangling
question: A pristine tree gave five thousand one hundred and twenty two ids and eleven `linkend` attributes pointing at ids that do not exist. After one `make html` that failed, the same count was zero. What were the eleven?
options:
  - text: Ids of tables that are generated during the build, so they exist only after the generators have run
    correct: true
    explain: The eleven were `keywords-table`, nine `wait-event-*-table` ids and `targets-meson-documentation`. All eleven are inside files that six Perl generators write, and `make html` ran all six before it stopped at `xmllint`. Forty one new ids appeared and the dangling count went to nought, which is the line between what the project maintains and what your machine produces, measured in links.
  - text: Links into the release notes, which are stripped out of a release tarball
    why: The release notes are in the tarball and are the second largest chapter in it at thirteen thousand five hundred lines. Nothing was stripped.
  - text: Broken links that the project has not noticed, since nothing validates them
    why: Something does validate them. `make check` runs `xmllint --valid` over the whole document, and a link to an id that does not exist is an error there - which is why the eleven resolve before any check can run.
  - text: External links written as `linkend` by mistake instead of `url`
    why: External links are `<ulink url=>` and there are one thousand and forty one of them. The eleven names are all ids in the project's own id style, and all eleven appeared in the tree once the generators ran.
```

```quiz
id: q-dg-configure-zero
question: A `./configure` run reported `checking for xmllint... no`, the same for `xsltproc`, `fop` and `dbtoepub`, and then exited nought. The previous lesson's `configure --enable-tap-tests` exited 1 on one missing Perl module. What makes the difference?
options:
  - text: The documentation is not part of the default build, so a missing documentation tool is recorded rather than treated as an unmet requirement
    correct: true
    explain: A `configure` run fails only when it cannot satisfy something it was asked for. `--enable-tap-tests` was an explicit request, so the missing module was fatal. Nobody asked for the manual - `make` at the top of the tree does not build it - so the four tools are tested, recorded as empty makefile variables and passed over. The failure, if it comes, comes later and only if you run `make` in the doc directory.
  - text: A tool is optional because it is a program, while a Perl module is a library and libraries are required
    why: Nothing in `configure` works that way. `--with-lz4` in the earlier lesson failed on a missing library header, and the four documentation tools are programs that are simply not required by the default build.
  - text: It found the libraries instead, since `libxml2` and `libxslt1.1` are installed
    why: Those libraries are what the server links. The four checks are for the command line tools and all four answered `no`, which is exactly why the lesson could not build the manual.
  - text: The exit status would have been 1 as well if the tree had been configured with `--enable-docs`
    why: There is no such option. The documentation build is selected by running `make` in `doc/src/sgml`, not by a `configure` flag, and the tools are detected whether you intend to use them or not.
```

```quiz
id: q-dg-missing-script
question: The file `src/Makefile.global` set `XMLLINT` to nothing, and the documentation makefile then read `XMLLINT = $(missing) xmllint`. What does that buy the build?
options:
  - text: A recipe can invoke `$(XMLLINT)` unconditionally, because on a machine without the tool the variable names a script whose job is to explain the absence
    correct: true
    explain: Every recipe in the makefile calls `$(XMLLINT)` with the real arguments. With the tool present the variable is its path plus `--nonet`. Without it the variable is `config/missing xmllint`, so the command still runs, prints a four line box naming the tool, and exits 1. The build fails at the point of use with a message about the tool rather than earlier with a message about a variable.
  - text: It makes the build skip the step and carry on, so a partial manual is produced
    why: The script exits 1 and `make` stopped, reporting `Error 1` against the `postgres-full.xml` target at line 72. Nothing was skipped and no HTML was produced.
  - text: It downloads the missing tool, which is why the recipe adds `--nonet` when the tool is present
    why: The script `config/missing` is fifty four lines of `sh` and fetches nothing. `--nonet` stops `xmllint` fetching the DocBook DTD over the network, which is a separate concern from the tool being installed.
  - text: It substitutes a Perl implementation of `xmllint`, which is why six generators still ran
    why: The six generators are separate programs that were going to run anyway. The default branch of `config/missing` prints an error and exits 1; it does no work of its own.
```

```quiz
id: q-dg-postgres-full
question: The targets `make html`, `make man` and `make check` all stopped on the same tool. Two of them named the same target, `postgres-full.xml`. Why can no output format be built without `xmllint`?
options:
  - text: Every format is an XSLT transform of one validated file that `xmllint` produces by expanding the entities
    correct: true
    explain: The first step of the build runs `xmllint --noent --valid` over `postgres.sgml` to produce `postgres-full.xml`, which is the whole manual as one file with every entity resolved and the result checked against the DTD. HTML, `man`, PDF and EPUB are then transforms of that file. `make check` runs the same validation with `--noout`, so it needs the tool without needing the file.
  - text: The tool `xmllint` is the HTML renderer, and the other formats are converted from the HTML
    why: The program `xsltproc` plus the DocBook stylesheets render; `xmllint` validates and expands. Only `postgres.txt` is derived from the HTML, and it is derived by a text browser rather than by `xmllint`.
  - text: The manual is stored as fragments that only `xmllint` can concatenate, which `cat` could do instead
    why: A plain `cat` would join the files but would not expand the hundred and seventy eight entity references in `filelist.sgml` or validate anything, which is the whole content of the step.
  - text: The tool `xmllint` generates the seven missing files, which is why six of them appeared during the run
    why: Four Perl scripts in the doc directory and one under `src/backend` generated those files, and all of them ran before `xmllint` was reached.
```

```quiz
id: q-dg-stub-pages
question: The tree holds a hundred and eighty three reference pages marked `<manvolnum>7</manvolnum>`, and this node has a hundred and eighty five installed section 7 pages. `TABLE.7.gz` is thirty eight bytes and holds the single line `.so man7/SELECT.7`. What produced the two extra pages?
options:
  - text: Two extra `refname` elements on one page, each of which the build installs as a one line stub pointing at the real page
    correct: true
    explain: The file `select.sgml` carries three `<refname>` elements - `SELECT`, `TABLE` and `WITH` - because one statement is documented once. Across the manual there are three hundred and fourteen names over three hundred and nine pages, and exactly two installed pages are a single line, which are those two. `.so` is troff's include directive, so `man 7 TABLE` reads `SELECT.7`.
  - text: Two pages that the packager wrote by hand and added to the package
    why: Both are generated. Every installed page carries a `Generator` comment naming the DocBook XSL stylesheets, and the two names come from `refname` elements in the source.
  - text: The two reference pages that have no `manvolnum`, which default to section 7
    why: Sixteen reference pages have no `manvolnum` and none of them is installed as a page. The two extras are names of a page that does have one.
  - text: Aliases created by the Debian alternatives system, like the symlink for `psql.1.gz`
    why: The alternatives symlink is in `/usr/share/man/man1` and points at a whole versioned directory. These two are real files inside the versioned directory, installed by the package, holding one troff directive each.
```

```quiz
id: q-dg-id-filename
question: The file `stylesheet.xsl` sets `use.id.as.filename` to 1, and `ref/select.sgml` begins `<refentry id="sql-select">`. What follows for the id attributes in this manual?
options:
  - text: Each one names the HTML file that element becomes, so an id is a public URL and renaming one breaks links from outside the project
    correct: true
    explain: With that parameter set, the chunking stylesheet names each output file after the id of the element it renders, so `sql-select` becomes `sql-select.html` and `functions-string` becomes `functions-string.html`. Every link anyone has ever saved into the manual is one of the five thousand one hundred and twenty two ids in these files, which is why an id is treated as an interface rather than as an internal label.
  - text: They are only used for the index, which is why eight hundred and eighty five index terms carry a `zone` attribute
    why: A `zone` attribute points an index term at an id, so the index is one consumer of ids. The parameter in the stylesheet is about file names, and the file names are what the outside world holds.
  - text: They must be unique only within a chapter, since each chapter renders to its own directory
    why: They must be unique across the whole manual - the probe checked, and found nought duplicates among five thousand one hundred and twenty two. The HTML build writes one flat directory.
  - text: They are generated from the title, which is why the reference pages are named after their statements
    why: They are written by hand in the source. `sql-createtable` is not derived from the title `CREATE TABLE` by any rule, which is the point of reading the two side by side.
```

```quiz
id: q-dg-latin1
question: The file `README.non-ASCII` restricts the whole manual to Latin-1 characters and bans numeric character escapes. Which of the four output formats imposes that rule?
options:
  - text: PDF, whose rendering engine displays a character outside Latin-1 as three hash marks
    correct: true
    explain: The README names all four formats and their repertoires. HTML and `man` take any Unicode character; PDF takes Latin-1 only; `info` is listed without a claim. So the restriction on every file in the manual comes from the weakest of the four renderers, and the automated half of the rule is `make check-nbsp`, which is one of the two checks that need no tools at all.
  - text: The `man` format, since troff predates Unicode and has no way to encode anything else
    why: The README says `man` supports all Unicode characters. It is the PDF engine that is limited.
  - text: HTML, because an entity reference is the only portable way to write a non-ASCII character in it
    why: The README says HTML supports all Unicode characters. Entities are offered as one of two allowed spellings, the other being UTF-8 bytes.
  - text: All four equally, which is why the rule is enforced by `grep` rather than by the renderers
    why: They are explicitly not equal - that difference is the whole argument of the file. The `grep` exists because the weakest renderer's limit has to be respected in the source, where no renderer is involved yet.
```

```quiz
id: q-dg-generated-tables
question: Appendix A of the manual is generated from `src/backend/utils/errcodes.txt` and the key word table from `src/include/parser/kwlist.h`, both by Perl scripts run during the documentation build. What does that arrangement buy?
options:
  - text: A table in the manual cannot disagree with the code, because both are rendered from the one file the code already uses
    correct: true
    explain: The input file `errcodes.txt` is where the server's error codes are defined and `kwlist.h` is the list the parser reads, so neither file exists for the manual's benefit. Generating the tables means a new error code or a new reserved word reaches the manual by the same commit that reaches the code, with no second copy to forget. The same pattern covers the wait event tables, the two feature tables and the meson target list.
  - text: The manual can be rebuilt without the source tree, since the tables ship pre-rendered
    why: The opposite. The seven generated files are absent from the tarball and the generators read inputs under `src`, so building the manual needs the source tree present.
  - text: It saves space in the tarball, which is why the tree is only twelve megabytes of SGML
    why: The generated files are twelve thousand lines together and would be a rounding error in a twenty nine megabyte archive. They are absent because they are build products, not to save space.
  - text: It lets a packager choose which error codes to document, by editing the generator
    why: Nothing in the build selects a subset. The generator renders the whole of its input, and a packager who edited it would be shipping a manual that disagrees with the server.
```

```quiz
id: q-dg-ld-page
question: Comparing section 1 `refentrytitle` elements in the tree against the installed pages gave three titles with no page - `ecpg`, `pg_config` and `ld`. What is `ld` doing in that list?
options:
  - text: It is a citation of the system linker's own page, and a `citerefentry` carries a title and a volume number exactly like a page header does
    correct: true
    explain: The extraction took every `<refentrytitle>` next to a `<manvolnum>`, and that shape belongs to two elements. A `<refmeta>` block heads a reference page; a `<citerefentry>` cites somebody else's page, and the installation chapter cites `ld(1)`. There are four `citerefentry` elements in the whole manual, so the measurement was three titles out of thirty eight wrong in a way that only reading the names reveals. The other two differences are real and have real explanations.
  - text: It is the reference page for the linker wrapper the project ships, which this packaged build does not install
    why: There is no such program. The project cites the system linker because the installation chapter discusses shared library linking.
  - text: It is a page the packager dropped, like the seventy two SPI pages in section 3
    why: The SPI pages exist in the tree as real reference pages and were not installed. There is no `ld` page in the tree to drop.
  - text: It is a stub name on another page, like `TABLE` and `WITH` on `SELECT`
    why: Those two are extra `refname` elements inside a `refnamediv` and both are installed as one line pages. `ld` appears in a citation and is installed by nothing here.
```

## What to remember

- The manual is source. `doc/src/sgml` holds three hundred and eighty nine
  DocBook XML files - a hundred and seventy chapters and two hundred and
  nineteen reference pages - three hundred and thirty six thousand lines, and
  they are versioned with the code and changed in the same commit. `doc` at the
  top of the tree is only two recursing makefiles and three files that point at
  the wiki.
- `postgres.sgml` is the book and holds almost no prose. Two hundred and ninety
  four lines, a DocBook 4.5 doctype, five entity declarations, eighty eight
  entity references and seven `<part>` elements. `filelist.sgml` declares one
  entity per chapter file and `reference.sgml` does the same for the reference
  pages.
- A reference page is a `refentry` whose id names the HTML file it becomes,
  because `stylesheet.xsl` sets `use.id.as.filename`. The five thousand one
  hundred and twenty two ids in this manual are effectively a public interface,
  which is why renaming one is not a cosmetic change.
- A pristine tree has eleven dangling `linkend` attributes, all of them into
  tables that do not exist yet. Six Perl generators write seven files during the
  build - the key word table from `kwlist.h`, appendix A from `errcodes.txt`,
  the wait event tables, the two feature tables, the meson target list - and
  afterwards there are forty one more ids and nought dangling links.
- Generating those tables is the point, not an optimisation. Every table that
  restates something the code already knows is rendered from the code's own
  copy, so the manual cannot disagree with the parser about a reserved word or
  with the server about an error code.
- The build needs the DocBook 4.5 DTD in its XML variant, the DocBook XSL
  stylesheets at 1.77.0 or newer, `xmllint` and `xsltproc`, plus `fop` for PDF
  and `dbtoepub` for EPUB. A missing documentation tool does not fail
  `configure` - it exits nought with the four checks answering `no` - because
  the default build does not build the manual.
- Without the tool, the makefile defines `XMLLINT = $(missing) xmllint`, so
  every recipe still has something to invoke and the failure arrives at the
  point of use with a four line message naming the tool.
- The first step of any format is `xmllint --noent --valid` producing
  `postgres-full.xml`, one file with every entity expanded and the whole
  document validated. HTML, `man`, PDF and EPUB are XSLT transforms of that one
  file, which is why no format can be built without `xmllint` and why
  `make check` is the same validation with `--noout`.
- `make check` also depends on `check-tabs` and `check-nbsp`, which are two
  project rules enforced by `grep` and Perl and need no documentation tools at
  all. No file in the manual holds a tab or a non-breaking space, and the
  Latin-1 restriction behind the second comes from the PDF renderer, which is
  the weakest of the four.
- This node has two hundred and twenty installed `man` pages that the packager
  built from these files, and their troff header names the generator. Thirty
  five in section 1, nought in section 3, a hundred and eighty five in section
  7 - against thirty eight, seventy two and a hundred and eighty three titles
  in the tree.
- Three differences, three reasons. `ecpg`'s page is absent because the program
  is; `pg_config`'s page is installed by `libpq-dev` outside the versioned
  directory; the seventy two SPI pages were simply not shipped; and section 7
  has two pages more than the source because `select.sgml` carries three
  `refname` elements and each extra name installs as one line of `.so`
  pointing at `SELECT.7`.
- A comparison can be wrong in a way only the names reveal. The thirty eight
  section 1 titles include `ld`, which is not a PostgreSQL page at all but one
  of the manual's four `citerefentry` citations of a system page - the same
  element shape as a page header.
- A documentation problem is a bug in this project. `problems.sgml` says that
  if it is not clear from the documentation whether you can do something, that
  is a bug in the documentation. Code bugs go to `pgsql-bugs` and documentation
  changes to `pgsql-docs`, and either way what is expected is a patch against
  these `.sgml` files.
- `README.links` and `README.non-ASCII` are the two conventions written down,
  and `docguide.sgml` holds the rest - the tool list, the detection by
  `configure`, the editor advice, and the Reference Pages style guide with its
  section order.
- All three engines ship `man` pages and only this one keeps the manual in the
  tree. MySQL's eighteen pages were generated from DocBook that is not in its
  source tree, author line `[FIXME: author]`; SQLite's single page is a hundred
  and sixty one lines of hand written nroff.

## Practical tasks

```task
id: p-dg-the-manual-as-source
title: "The manual as source"
folder: /home/learner/lab/dg-t1
timeout: 300
setup: |
  set -e
  S=/home/learner/lab/dg-src
  W=/home/learner/lab/dg-t1
  mkdir -p $S
  if [ ! -s $S/postgresql-18.6.tar.gz ]; then
    if [ -s /home/learner/lab/tp/postgresql-18.6.tar.gz ]; then
      cp /home/learner/lab/tp/postgresql-18.6.tar.gz $S/
    else
      cd $S && curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz
    fi
  fi
  rm -rf $W
  mkdir -p $W
  cd $W
  tar xf $S/postgresql-18.6.tar.gz
goal: |
  A source tree straight out of the tarball is unpacked in this folder, at
  `postgresql-18.6`, and nothing in it is built - every count below is of the manual as the
  project published it. Read `doc/src/sgml` well enough to find anything in it.
  
  Write four files in this folder.
  
  In `files.txt`: what `doc` at the top of the tree holds, the line counts of its three
  short files and the whole of one of them; then how many chapter files and reference pages
  and stylesheets the manual is, and every entry under it that is not an `.sgml` file; then
  the eight biggest chapters and the six biggest reference pages; then the whole manual's
  files and lines and words and megabytes, and the word count again with the markup
  stripped.
  
  In `book.txt`: the line counts of `postgres.sgml` and the two file lists, the doctype,
  every entity declaration with its line, how many entity references the book holds and how
  many parts, and the line each part begins on; then how many entities `filelist.sgml`
  declares and how many references `reference.sgml` holds, with its three `<reference>`
  elements; then the seven files the manual refers to that are not in the tree, and the line
  counts of the four generators that write them.
  
  In `pages.txt`: the first thirty lines of `ref/select.sgml`; then the census of reference
  pages - `refentry`, `refname`, `refpurpose` and `manvolnum` - with the split by section;
  then which chapter files hold a `refentry`, how many of the files under `ref` do and the
  one that does not; then the section order the style guide requires.
  
  In `links.txt`: how many `id` attributes and `xreflabel`s and `linkend`s and `xref`s and
  `link`s and `ulink`s the manual holds; then how many ids and linkends are distinct, how
  many ids are duplicated, how many linkends point at an id that is not there, and all of
  those by name; then the index - `indexterm`, the `zone` attribute and `citerefentry`.
hints:
  - 'Concatenating every `.sgml` file into one scratch file makes each later count a single pass over one file; remove the scratch file at the end so only the four results are left.'
  - '`grep -ohE ''id="[^"]+"''` prints every attribute rather than every line that holds one, which matters because a line can carry two.'
  - '`comm` wants both of its inputs sorted and de-duplicated, and `comm -13` prints only what the second list holds - which is exactly what a link to a missing id is.'
  - 'The section order is a list of `<term>` elements inside the style guide''s Reference Pages section, so print that window with `sed -n` between two titles and then strip the tags.'
solution: |
  cd /home/learner/lab/dg-t1
  W=/home/learner/lab/dg-t1
  T=$W/postgresql-18.6
  D=$T/doc/src/sgml
  TR='s/[[:space:]]+$//'
  cd $D
  
  echo "=== the doc directory" > $W/files.txt
  ls -F $T/doc >> $W/files.txt
  wc -l $T/doc/KNOWN_BUGS $T/doc/MISSING_FEATURES $T/doc/TODO | sed "s|$T/||" | expand -t 8 >> $W/files.txt
  cat $T/doc/TODO | expand -t 8 >> $W/files.txt
  echo "--- the manual as files" >> $W/files.txt
  printf "chapter files %s  reference pages %s  stylesheets %s  other %s\n" "$(ls *.sgml | grep -c '')" "$(ls ref/*.sgml | grep -c '')" "$(ls *.xsl | grep -c '')" "$(ls | grep -vc 'sgml$')" >> $W/files.txt
  ls | grep -v "\.sgml$" | paste -sd" " - | fold -w 76 | sed -E "$TR" >> $W/files.txt
  echo "--- the biggest chapters" >> $W/files.txt
  wc -l *.sgml | sort -rn | sed -n "2,9p" | expand -t 8 >> $W/files.txt
  echo "--- the biggest reference pages" >> $W/files.txt
  wc -l ref/*.sgml | sort -rn | sed -n "2,7p" | expand -t 8 >> $W/files.txt
  echo "--- all of it" >> $W/files.txt
  cat *.sgml ref/*.sgml > $W/all.sgml
  printf "files %s  lines %s  words %s  megabytes %s\n" "$(ls *.sgml ref/*.sgml | grep -c '')" "$(grep -c '' $W/all.sgml)" "$(wc -w < $W/all.sgml)" "$(du -m $W/all.sgml | cut -f1)" >> $W/files.txt
  printf "words with the markup stripped %s\n" "$(sed 's/<[^>]*>//g' $W/all.sgml | wc -w)" >> $W/files.txt
  
  echo "=== the book" > $W/book.txt
  wc -l postgres.sgml filelist.sgml reference.sgml | expand -t 8 >> $W/book.txt
  sed -n "3,4p" postgres.sgml | expand -t 4 | cut -c1-74 >> $W/book.txt
  grep -n '<!ENTITY' postgres.sgml | expand -t 4 | cut -c1-74 >> $W/book.txt
  printf "entity references %s  parts %s\n" "$(grep -cE '^ *&[a-zA-Z0-9.-]+;' postgres.sgml)" "$(grep -c '<part id=' postgres.sgml)" >> $W/book.txt
  grep -n "<part id=" postgres.sgml | expand -t 4 >> $W/book.txt
  echo "--- the two file lists" >> $W/book.txt
  printf "filelist entities %s  reference entity references %s\n" "$(grep -c '<!ENTITY' filelist.sgml)" "$(grep -cE '^ *&[a-zA-Z0-9.-]+;' reference.sgml)" >> $W/book.txt
  grep -n "<reference id=" reference.sgml | expand -t 4 >> $W/book.txt
  echo "--- what is not here yet" >> $W/book.txt
  for F in version.sgml features-supported.sgml features-unsupported.sgml errcodes-table.sgml keywords-table.sgml targets-meson.sgml wait_event_types.sgml; do
    printf "%-26s %s\n" "$F" "$(test -f $F && echo present || echo ABSENT)" >> $W/book.txt
  done
  wc -l generate-errcodes-table.pl generate-keywords-table.pl generate-targets-meson.pl mk_feature_tables.pl | expand -t 8 >> $W/book.txt
  
  echo "=== one reference page" > $W/pages.txt
  sed -n "1,30p" ref/select.sgml | expand -t 4 | cut -c1-74 | sed -E "$TR" >> $W/pages.txt
  echo "--- the census" >> $W/pages.txt
  printf "refentry %s  refname %s  refpurpose %s  manvolnum %s\n" "$(grep -ohE '<refentry[ >]' *.sgml ref/*.sgml | grep -c '')" "$(grep -oh '<refname>' *.sgml ref/*.sgml | grep -c '')" "$(grep -oh '<refpurpose>' *.sgml ref/*.sgml | grep -c '')" "$(grep -ohE '<manvolnum>[0-9]</manvolnum>' *.sgml ref/*.sgml | grep -c '')" >> $W/pages.txt
  grep -ohE '<manvolnum>[0-9]</manvolnum>' *.sgml ref/*.sgml | sed 's/[^0-9]//g' | sort | uniq -c | expand -t 8 >> $W/pages.txt
  echo "--- where they live" >> $W/pages.txt
  grep -l "<refentry" *.sgml | paste -sd" " - >> $W/pages.txt
  printf "reference pages under ref %s of %s files, the exception being %s\n" "$(grep -l '<refentry' ref/*.sgml | grep -c '')" "$(ls ref/*.sgml | grep -c '')" "$(grep -L '<refentry' ref/*.sgml)" >> $W/pages.txt
  echo "--- the section order the style guide requires" >> $W/pages.txt
  sed -n "/<title>Reference Pages<\/title>/,/Compatibility<\/term>/p" docguide.sgml | grep "<term>" | sed 's/<[^>]*>//g' | sed "s/^ *//" | paste -sd" " - | fold -w 76 >> $W/pages.txt
  
  echo "=== ids and links" > $W/links.txt
  printf "id attributes %s  xreflabel %s  linkend %s  xref %s  link %s  ulink %s\n" "$(grep -ohE 'id="[^"]+"' $W/all.sgml | grep -c '')" "$(grep -c xreflabel $W/all.sgml)" "$(grep -ohE 'linkend="[^"]+"' $W/all.sgml | grep -c '')" "$(grep -c '<xref' $W/all.sgml)" "$(grep -c '<link ' $W/all.sgml)" "$(grep -c '<ulink' $W/all.sgml)" >> $W/links.txt
  grep -ohE 'id="[^"]+"' $W/all.sgml | sed 's/id="//; s/"//' | sort > $W/ids.txt
  grep -ohE 'linkend="[^"]+"' $W/all.sgml | sed 's/linkend="//; s/"//' | sort -u > $W/lk.txt
  sort -u $W/ids.txt > $W/idsu.txt
  printf "distinct ids %s  distinct linkends %s  duplicate ids %s  dangling linkends %s\n" "$(grep -c '' $W/idsu.txt)" "$(grep -c '' $W/lk.txt)" "$(uniq -d $W/ids.txt | grep -c '')" "$(comm -13 $W/idsu.txt $W/lk.txt | grep -c '')" >> $W/links.txt
  comm -13 $W/idsu.txt $W/lk.txt >> $W/links.txt
  echo "--- the index" >> $W/links.txt
  printf "indexterm %s  zone attribute %s  citerefentry %s\n" "$(grep -c '<indexterm' $W/all.sgml)" "$(grep -c 'indexterm zone' $W/all.sgml)" "$(grep -c '<citerefentry' $W/all.sgml)" >> $W/links.txt
  cd $W
  rm -f all.sgml ids.txt idsu.txt lk.txt
  ls *.txt | paste -sd" " -
checks:
  - name: "the manual as files"
    run: cd /home/learner/lab/dg-t1 && test -s files.txt && cat files.txt
    expect: |
      === the doc directory
      KNOWN_BUGS
      MISSING_FEATURES
      Makefile
      TODO
      src/
        3 doc/KNOWN_BUGS
        3 doc/MISSING_FEATURES
        3 doc/TODO
        9 total
      The TODO list is now maintained at:
      
              https://wiki.postgresql.org/wiki/Todo
      --- the manual as files
      chapter files 170  reference pages 219  stylesheets 9  other 25
      Makefile README.links README.non-ASCII generate-errcodes-table.pl generate-k
      eywords-table.pl generate-targets-meson.pl images keywords meson.build mk_fe
      ature_tables.pl ref stylesheet-common.xsl stylesheet-fo.xsl stylesheet-html-
      common.xsl stylesheet-html-nochunk.xsl stylesheet-man.xsl stylesheet-speedup
      -common.xsl stylesheet-speedup-xhtml.xsl stylesheet-text.xsl stylesheet.css
      stylesheet.css.xml stylesheet.xsl targets-meson.txt version.sgml.in xmltools
      _dep_wrapper
      --- the biggest chapters
        32046 func.sgml
        13518 release-18.sgml
        13122 config.sgml
        11330 libpq.sgml
        10094 ecpg.sgml
         9776 catalogs.sgml
         8680 information_schema.sgml
         7892 protocol.sgml
      --- the biggest reference pages
         5754 ref/psql-ref.sgml
         2995 ref/pgbench.sgml
         2624 ref/create_table.sgml
         2213 ref/select.sgml
         1905 ref/pg_dump.sgml
         1880 ref/alter_table.sgml
      --- all of it
      files 389  lines 335972  words 1232794  megabytes 12
      words with the markup stripped 1070248
  - name: "the book, and the two file lists"
    run: cd /home/learner/lab/dg-t1 && test -s book.txt && cat book.txt
    expect: |
      === the book
        294 postgres.sgml
        205 filelist.sgml
        298 reference.sgml
        797 total
      <!DOCTYPE book PUBLIC "-//OASIS//DTD DocBook XML V4.5//EN"
                "http://www.oasis-open.org/docbook/xml/4.5/docbookx.dtd"
      7:<!ENTITY % version SYSTEM "version.sgml">
      9:<!ENTITY % filelist SYSTEM "filelist.sgml">
      12:<!ENTITY commit_baseurl "https://postgr.es/c/">
      13:<!ENTITY reference  SYSTEM "reference.sgml">
      20:<!ENTITY zwsp "&#x200B;">
      entity references 88  parts 7
      36: <part id="tutorial">
      67: <part id="sql">
      119: <part id="admin">
      173: <part id="client-interfaces">
      197: <part id="server-programming">
      238: <part id="internals">
      271: <part id="appendixes">
      --- the two file lists
      filelist entities 178  reference entity references 218
      22: <reference id="sql-commands">
      222: <reference id="reference-client">
      268: <reference id="reference-server">
      --- what is not here yet
      version.sgml               ABSENT
      features-supported.sgml    ABSENT
      features-unsupported.sgml  ABSENT
      errcodes-table.sgml        ABSENT
      keywords-table.sgml        ABSENT
      targets-meson.sgml         ABSENT
      wait_event_types.sgml      ABSENT
        59 generate-errcodes-table.pl
       139 generate-keywords-table.pl
        63 generate-targets-meson.pl
        77 mk_feature_tables.pl
       338 total
  - name: "one reference page, and the census"
    run: cd /home/learner/lab/dg-t1 && test -s pages.txt && cat pages.txt
    expect: |
      === one reference page
      <!--
      doc/src/sgml/ref/select.sgml
      PostgreSQL documentation
      -->
      
      <refentry id="sql-select">
       <indexterm zone="sql-select">
        <primary>SELECT</primary>
       </indexterm>
      
       <indexterm zone="sql-select">
        <primary>TABLE command</primary>
       </indexterm>
      
       <indexterm zone="sql-select">
        <primary>WITH</primary>
        <secondary>in SELECT</secondary>
       </indexterm>
      
       <refmeta>
        <refentrytitle>SELECT</refentrytitle>
        <manvolnum>7</manvolnum>
        <refmiscinfo>SQL - Language Statements</refmiscinfo>
       </refmeta>
      
       <refnamediv>
        <refname>SELECT</refname>
        <refname>TABLE</refname>
        <refname>WITH</refname>
        <refpurpose>retrieve rows from a table or view</refpurpose>
      --- the census
      refentry 309  refname 314  refpurpose 309  manvolnum 293
           38 1
           72 3
          183 7
      --- where they live
      config.sgml dblink.sgml ecpg.sgml installation.sgml oid2name.sgml plperl.sgml spi.sgml vacuumlo.sgml
      reference pages under ref 218 of 219 files, the exception being ref/allfiles.sgml
      --- the section order the style guide requires
      Name Synopsis Description Options Exit Status Usage Environment Files Diagno
      stics Notes Examples History Author See Also
  - name: "ids and links"
    run: cd /home/learner/lab/dg-t1 && test -s links.txt && cat links.txt
    expect: |
      === ids and links
      id attributes 5122  xreflabel 646  linkend 7059  xref 4891  link 1484  ulink 1041
      distinct ids 5122  distinct linkends 2165  duplicate ids 0  dangling linkends 11
      keywords-table
      targets-meson-documentation
      wait-event-activity-table
      wait-event-bufferpin-table
      wait-event-client-table
      wait-event-extension-table
      wait-event-io-table
      wait-event-ipc-table
      wait-event-lock-table
      wait-event-lwlock-table
      wait-event-timeout-table
      --- the index
      indexterm 3466  zone attribute 885  citerefentry 4
```

```task
id: p-dg-the-documentation-build
title: "The documentation build"
folder: /home/learner/lab/dg-t2
timeout: 300
setup: |
  set -e
  S=/home/learner/lab/dg-src
  W=/home/learner/lab/dg-t2
  mkdir -p $S
  if [ ! -s $S/postgresql-18.6.tar.gz ]; then
    if [ -s /home/learner/lab/tp/postgresql-18.6.tar.gz ]; then
      cp /home/learner/lab/tp/postgresql-18.6.tar.gz $S/
    else
      cd $S && curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz
    fi
  fi
  rm -rf $W
  mkdir -p $W
  cd $W
  tar xf $S/postgresql-18.6.tar.gz
goal: |
  The same tree is unpacked in this folder, at `postgresql-18.6`. Find out what a
  documentation build needs, run it as far as this machine will let you, and measure what it
  produced before it stopped.
  
  Write four files in this folder.
  
  In `tools.txt`: which of seven documentation tools are on the path, whether the two
  DocBook directories are present, how many `docbookx.dtd` files and stylesheet directories
  there are, and every installed package whose name mentions `libxml2`, `libxslt` or
  `docbook`; then the checking lines the manual says a configure run prints; then your own
  `./configure` with its exit status and its check count, its four answers for those tools,
  what `src/Makefile.global` set the four variables to, and the lines of the documentation
  makefile that cover a tool that is not there.
  
  In `build.txt`: what `make html` exits with, how many lines it printed and all of them;
  then the line count of the script it ran instead of the tool and the branch of it that
  printed the message; then `make man` and `make check` with their exit statuses and their
  output, and the line of the makefile that says what `check` depends on; then the two
  checks that need no tools at all with their exit statuses and output line counts, and how
  many files in the manual hold a tab or a non-breaking space.
  
  In `generated.txt`: the line count of each of the seven files the build generates, the
  whole of the smallest and the first line or two of three of the others; then the four
  generators in the documentation directory with their line counts, the four files under
  `src` that they read, and how many key word lists the manual keeps for the standard.
  
  In `links2.txt`: the manual's files and lines and distinct ids and distinct linkends
  before the build, with every linkend that points at nothing; then the same four counts
  after it, how many ids are new, and all of them by name.
hints:
  - 'Scan the link graph before you run `configure`, because the build writes seven more files into that same directory and they are what the second scan is for.'
  - 'A make that fails prints little and exits non-zero, so redirect it with `> file 2>&1` and read `$?` on the very next line - any command in between replaces it.'
  - 'The script `config/missing` ends in a `case` statement, and `sed -n ''/^    \*)/,/esac/p''` prints its default branch.'
  - '`grep -lP ''\t''` lists the files that hold a tab and `grep -lP ''\xC2\xA0''` the ones that hold a non-breaking space, which is what the two tool-free checks are checking.'
solution: |
  cd /home/learner/lab/dg-t2
  W=/home/learner/lab/dg-t2
  T=$W/postgresql-18.6
  D=$T/doc/src/sgml
  TR='s/[[:space:]]+$//'
  cd $D
  
  echo "=== the tools a documentation build needs" > $W/tools.txt
  for P in xmllint xsltproc fop dbtoepub dblatex docbook2man pandoc; do
    printf "%-14s %s\n" "$P" "$(command -v $P || echo MISSING)" >> $W/tools.txt
  done
  for DIR in /usr/share/xml/docbook /usr/share/sgml; do
    printf "%-24s %s\n" "$DIR" "$(test -d $DIR && echo present || echo ABSENT)" >> $W/tools.txt
  done
  printf "docbookx.dtd files %s  stylesheet directories %s\n" "$(find /usr/share /etc/xml -name docbookx.dtd 2> /dev/null | grep -c '')" "$(ls -d /usr/share/xml/docbook/stylesheet/* 2> /dev/null | grep -c '')" >> $W/tools.txt
  dpkg -l 2> /dev/null | awk '/libxml2|libxslt|docbook/ {print $2}' | paste -sd" " - >> $W/tools.txt
  echo "--- what the manual says the detection looks like" >> $W/tools.txt
  sed -n "238,262p" docguide.sgml | sed 's/<[^>]*>//g' | grep "^ *checking" | sed "s/^ *//" >> $W/tools.txt
  
  echo "=== the link graph before the build" > $W/links2.txt
  cat *.sgml ref/*.sgml > $W/all.sgml
  grep -ohE 'id="[^"]+"' $W/all.sgml | sed 's/id="//; s/"//' | sort -u > $W/ids.txt
  grep -ohE 'linkend="[^"]+"' $W/all.sgml | sed 's/linkend="//; s/"//' | sort -u > $W/lk.txt
  printf "files %s  lines %s  ids %s  linkends %s  dangling %s\n" "$(ls *.sgml ref/*.sgml | grep -c '')" "$(grep -c '' $W/all.sgml)" "$(grep -c '' $W/ids.txt)" "$(grep -c '' $W/lk.txt)" "$(comm -13 $W/ids.txt $W/lk.txt | grep -c '')" >> $W/links2.txt
  comm -13 $W/ids.txt $W/lk.txt >> $W/links2.txt
  
  echo "--- our own configure" >> $W/tools.txt
  cd $T
  ./configure > $W/conf.log 2>&1
  E=$?
  printf "[exit %s]  checking lines %s\n" "$E" "$(grep -c '^checking' $W/conf.log)" >> $W/tools.txt
  grep -E "^checking for (xmllint|xsltproc|fop|dbtoepub)" $W/conf.log >> $W/tools.txt
  grep -E "^(XMLLINT|XSLTPROC|FOP|DBTOEPUB|missing)" src/Makefile.global | expand -t 8 | cut -c1-74 | sed -E "$TR" >> $W/tools.txt
  cd $D
  grep -nE "ifdef (XMLLINT|XSLTPROC)" -A3 Makefile | expand -t 8 | cut -c1-74 >> $W/tools.txt
  
  echo "=== make html" > $W/build.txt
  make html > $W/html.log 2>&1
  E=$?
  printf "[exit %s]  lines %s\n" "$E" "$(grep -c '' $W/html.log)" >> $W/build.txt
  cat $W/html.log | expand -t 8 | fold -w 92 >> $W/build.txt
  echo "--- the script it ran instead of the tool" >> $W/build.txt
  wc -l $T/config/missing | sed "s|$T/||" | expand -t 8 >> $W/build.txt
  sed -n "/^    \*)/,/esac/p" $T/config/missing | expand -t 8 | sed -E "$TR" >> $W/build.txt
  echo "--- man and check" >> $W/build.txt
  make man > $W/man.log 2>&1
  E=$?
  printf "make man [exit %s]\n" "$E" >> $W/build.txt
  cat $W/man.log | expand -t 8 | fold -w 92 >> $W/build.txt
  make check > $W/check.log 2>&1
  E=$?
  printf "make check [exit %s]\n" "$E" >> $W/build.txt
  cat $W/check.log | expand -t 8 | fold -w 92 >> $W/build.txt
  grep -n "^check:" Makefile | expand -t 8 >> $W/build.txt
  echo "--- the two checks that need no tools" >> $W/build.txt
  make check-tabs > $W/tabs.log 2>&1
  E=$?
  printf "check-tabs [exit %s] output lines %s\n" "$E" "$(grep -c '' $W/tabs.log)" >> $W/build.txt
  make check-nbsp > $W/nbsp.log 2>&1
  E=$?
  printf "check-nbsp [exit %s] output lines %s\n" "$E" "$(grep -c '' $W/nbsp.log)" >> $W/build.txt
  printf "tabs in the sgml %s  non-breaking spaces %s\n" "$(grep -lP '\t' *.sgml ref/*.sgml 2> /dev/null | grep -c '')" "$(grep -lP '\xC2\xA0' *.sgml ref/*.sgml 2> /dev/null | grep -c '')" >> $W/build.txt
  
  echo "=== what the build generated" > $W/generated.txt
  for F in version.sgml features-supported.sgml features-unsupported.sgml errcodes-table.sgml keywords-table.sgml targets-meson.sgml wait_event_types.sgml; do
    printf "%-26s %6s lines\n" "$F" "$(grep -c '' $F 2> /dev/null)" >> $W/generated.txt
  done
  cat version.sgml >> $W/generated.txt
  head -2 keywords-table.sgml | expand -t 4 | cut -c1-74 >> $W/generated.txt
  head -1 errcodes-table.sgml >> $W/generated.txt
  head -1 targets-meson.sgml | cut -c1-74 >> $W/generated.txt
  echo "--- the generators and what they read" >> $W/generated.txt
  wc -l generate-errcodes-table.pl generate-keywords-table.pl generate-targets-meson.pl mk_feature_tables.pl | expand -t 8 >> $W/generated.txt
  wc -l ../../../src/include/parser/kwlist.h ../../../src/backend/utils/errcodes.txt ../../../src/backend/utils/activity/wait_event_names.txt ../../../src/backend/catalog/sql_features.txt | expand -t 8 >> $W/generated.txt
  printf "keyword lists for the standard %s\n" "$(ls keywords | grep -c '')" >> $W/generated.txt
  ls keywords | paste -sd" " - | fold -w 76 >> $W/generated.txt
  
  echo "=== and the link graph after it" >> $W/links2.txt
  cat *.sgml ref/*.sgml > $W/all2.sgml
  grep -ohE 'id="[^"]+"' $W/all2.sgml | sed 's/id="//; s/"//' | sort -u > $W/ids2.txt
  grep -ohE 'linkend="[^"]+"' $W/all2.sgml | sed 's/linkend="//; s/"//' | sort -u > $W/lk2.txt
  printf "files %s  lines %s  ids %s  linkends %s  dangling %s\n" "$(ls *.sgml ref/*.sgml | grep -c '')" "$(grep -c '' $W/all2.sgml)" "$(grep -c '' $W/ids2.txt)" "$(grep -c '' $W/lk2.txt)" "$(comm -13 $W/ids2.txt $W/lk2.txt | grep -c '')" >> $W/links2.txt
  printf "new ids %s\n" "$(comm -13 $W/ids.txt $W/ids2.txt | grep -c '')" >> $W/links2.txt
  comm -13 $W/ids.txt $W/ids2.txt | paste -sd" " - | fold -w 76 >> $W/links2.txt
  cd $W
  rm -f all.sgml all2.sgml ids.txt ids2.txt lk.txt lk2.txt conf.log html.log man.log check.log tabs.log nbsp.log
  ls *.txt | paste -sd" " -
checks:
  - name: "the tools, and our own configure"
    run: cd /home/learner/lab/dg-t2 && test -s tools.txt && cat tools.txt
    expect: |
      === the tools a documentation build needs
      xmllint        MISSING
      xsltproc       MISSING
      fop            MISSING
      dbtoepub       MISSING
      dblatex        MISSING
      docbook2man    MISSING
      pandoc         MISSING
      /usr/share/xml/docbook   ABSENT
      /usr/share/sgml          ABSENT
      docbookx.dtd files 0  stylesheet directories 0
      libxml2-16:arm64 libxml2-dev:arm64 libxslt1.1:arm64
      --- what the manual says the detection looks like
      checking for xmllint... xmllint
      checking for xsltproc... xsltproc
      checking for fop... fop
      checking for dbtoepub... dbtoepub
      --- our own configure
      [exit 0]  checking lines 320
      checking for xmllint... no
      checking for xsltproc... no
      checking for fop... no
      checking for dbtoepub... no
      missing         = $(SHELL) $(top_srcdir)/config/missing
      DBTOEPUB        =
      FOP                             =
      XMLLINT                 =
      XSLTPROC                =
      43:ifdef XMLLINT
      44-XMLLINT := $(XMLLINT) --nonet
      45-else
      46-XMLLINT = $(missing) xmllint
      --
      49:ifdef XSLTPROC
      50-XSLTPROC := $(XSLTPROC) --nonet
      51-else
      52-XSLTPROC = $(missing) xsltproc
  - name: "make html, man and check"
    run: cd /home/learner/lab/dg-t2 && test -s build.txt && cat build.txt
    expect: |
      === make html
      [exit 2]  lines 15
      { \
        echo "<!ENTITY version \"18.6\">"; \
        echo "<!ENTITY majorversion \"18\">"; \
      } > version.sgml
      '/usr/bin/perl' ./mk_feature_tables.pl YES ../../../src/backend/catalog/sql_feature_packages
      .txt ../../../src/backend/catalog/sql_features.txt > features-supported.sgml
      '/usr/bin/perl' ./mk_feature_tables.pl NO ../../../src/backend/catalog/sql_feature_packages.
      txt ../../../src/backend/catalog/sql_features.txt > features-unsupported.sgml
      '/usr/bin/perl' ./generate-errcodes-table.pl ../../../src/backend/utils/errcodes.txt > errco
      des-table.sgml
      '/usr/bin/perl' ./generate-keywords-table.pl . > keywords-table.sgml
      '/usr/bin/perl' ./generate-targets-meson.pl targets-meson.txt generate-targets-meson.pl > ta
      rgets-meson.sgml
      '/usr/bin/perl' ../../../src/backend/utils/activity/generate-wait_event_types.pl --docs ../.
      ./../src/backend/utils/activity/wait_event_names.txt
      /bin/sh ../../../config/missing xmllint --path . --path . --output postgres-full.xml --noent
       --valid postgres.sgml
      ***
      ERROR: `xmllint' is missing on your system.
      ***
      make: *** [Makefile:72: postgres-full.xml] Error 1
      --- the script it ran instead of the tool
      54 config/missing
          *)
              # `missing something-or-other'
              echo "\
      ***
      ERROR: \`$1' is missing on your system.
      ***" >&2
              exit 1
              ;;
      esac
      --- man and check
      make man [exit 2]
      /bin/sh ../../../config/missing xmllint --path . --path . --output postgres-full.xml --noent
       --valid postgres.sgml
      ***
      ERROR: `xmllint' is missing on your system.
      ***
      make: *** [Makefile:72: postgres-full.xml] Error 1
      make check [exit 2]
      /bin/sh ../../../config/missing xmllint --path . --path . --noout --valid postgres.sgml
      ***
      ERROR: `xmllint' is missing on your system.
      ***
      make: *** [Makefile:204: check] Error 1
      203:check: postgres.sgml $(ALL_SGML) check-tabs check-nbsp
      --- the two checks that need no tools
      check-tabs [exit 0] output lines 0
      check-nbsp [exit 0] output lines 0
      tabs in the sgml 0  non-breaking spaces 0
  - name: "what the build generated"
    run: cd /home/learner/lab/dg-t2 && test -s generated.txt && cat generated.txt
    expect: |
      === what the build generated
      version.sgml                    2 lines
      features-supported.sgml      2756 lines
      features-unsupported.sgml    1778 lines
      errcodes-table.sgml          1526 lines
      keywords-table.sgml          5932 lines
      targets-meson.sgml            275 lines
      wait_event_types.sgml        1231 lines
      <!ENTITY version "18.6">
      <!ENTITY majorversion "18">
      <!-- autogenerated, do not edit -->
      <table id="keywords-table">
      <!-- autogenerated from src/backend/utils/errcodes.txt, do not edit -->
      <!-- autogenerated from doc/src/sgml/targets-meson.txt, do not edit -->
      --- the generators and what they read
        59 generate-errcodes-table.pl
       139 generate-keywords-table.pl
        63 generate-targets-meson.pl
        77 mk_feature_tables.pl
       338 total
         521 ../../../src/include/parser/kwlist.h
         501 ../../../src/backend/utils/errcodes.txt
         431 ../../../src/backend/utils/activity/wait_event_names.txt
         755 ../../../src/backend/catalog/sql_features.txt
        2208 total
      keyword lists for the standard 14
      sql1992-nonreserved.txt sql1992-reserved.txt sql2016-02-nonreserved.txt sql2
      016-02-reserved.txt sql2016-09-nonreserved.txt sql2016-09-reserved.txt sql20
      16-14-nonreserved.txt sql2016-14-reserved.txt sql2023-02-nonreserved.txt sql
      2023-02-reserved.txt sql2023-09-nonreserved.txt sql2023-09-reserved.txt sql2
      023-14-nonreserved.txt sql2023-14-reserved.txt
  - name: "the link graph, before and after"
    run: cd /home/learner/lab/dg-t2 && test -s links2.txt && cat links2.txt
    expect: |
      === the link graph before the build
      files 389  lines 335972  ids 5122  linkends 2165  dangling 11
      keywords-table
      targets-meson-documentation
      wait-event-activity-table
      wait-event-bufferpin-table
      wait-event-client-table
      wait-event-extension-table
      wait-event-io-table
      wait-event-ipc-table
      wait-event-lock-table
      wait-event-lwlock-table
      wait-event-timeout-table
      === and the link graph after it
      files 396  lines 349472  ids 5163  linkends 2166  dangling 0
      new ids 41
      keywords-table meson-target-all meson-target-alldocs meson-target-backend me
      son-target-bin meson-target-clean meson-target-contrib meson-target-doc-src-
      sgml-postgres-A4.pdf meson-target-doc-src-sgml-postgres-US.pdf meson-target-
      doc-src-sgml-postgres.html meson-target-docs meson-target-expand-dat-files m
      eson-target-help meson-target-html meson-target-install meson-target-install
      -docs meson-target-install-html meson-target-install-man meson-target-instal
      l-quiet meson-target-install-world meson-target-man meson-target-pl meson-ta
      rget-reformat-dat-files meson-target-test meson-target-uninstall meson-targe
      t-update-unicode meson-target-world targets-meson-code targets-meson-develop
      er targets-meson-documentation targets-meson-installation targets-meson-othe
      r wait-event-activity-table wait-event-bufferpin-table wait-event-client-tab
      le wait-event-extension-table wait-event-io-table wait-event-ipc-table wait-
      event-lock-table wait-event-lwlock-table wait-event-timeout-table
```

```task
id: p-dg-the-built-manual-and-the-process
title: "The built manual, and the process"
folder: /home/learner/lab/dg-t3
timeout: 300
setup: |
  set -e
  S=/home/learner/lab/dg-src
  W=/home/learner/lab/dg-t3
  mkdir -p $S
  if [ ! -s $S/postgresql-18.6.tar.gz ]; then
    if [ -s /home/learner/lab/tp/postgresql-18.6.tar.gz ]; then
      cp /home/learner/lab/tp/postgresql-18.6.tar.gz $S/
    else
      cd $S && curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz
    fi
  fi
  rm -rf $W
  mkdir -p $W
  cd $W
  tar xf $S/postgresql-18.6.tar.gz
goal: |
  The same tree is unpacked in this folder, at `postgresql-18.6`, and the
  packaged server's own `man` pages are installed under `/usr/share/postgresql/18/man`.
  Compare the reference pages in the tree with the pages a packager built from them, and
  read what the project asks of a documentation change.
  
  Write four files in this folder.
  
  In `installed.txt`: how many pages are installed in each of three sections, the total, and
  which packages own two of them; then for each section how many titles are in the tree
  against how many pages are installed, with both difference counts; then the three
  differences by name, and whether `ecpg` and `pg_config` are here at all; then which
  installed pages are a single line.
  
  In `onepage.txt`: the first twelve lines of `man psql` as this node renders it; then the
  first ten lines of the troff it was built from, and the troff line counts of that page and
  of `SELECT`; then the lines of `ref/psql-ref.sgml` that header came from; then how `man`
  finds the page and where it resolves to, the sizes of two section 7 pages, and the whole
  of the smaller one.
  
  In `conventions.txt`: the line counts of the two READMEs, the guidelines out of the first
  and the format list out of the second; then the stylesheets with their line counts, the
  two settings in `stylesheet.xsl` that decide the output file names, and the ids three
  pages of the manual are named by; then the editor settings the project ships, with their
  line counts.
  
  In `process.txt`: the line count of `problems.sgml` and what it says about a documentation
  bug, every line of it that names a mailing list, and where the entity behind every commit
  link is declared and how many times the release notes use it; then where `man` finds the
  other two engines' pages, how many each has, the header of one page from each, and their
  troff line counts.
hints:
  - 'A `<refentrytitle>` next to a `<manvolnum>` heads a reference page in one element and cites somebody else''s page in another, so read the names a comparison hands you rather than trusting its counts.'
  - '`comm -23` prints what only the first list holds and `comm -13` what only the second holds, and both want their inputs sorted and unique.'
  - 'An installed section 7 page whose file name holds an underscore is a statement whose name holds a space, so undo that with `sed` before the two lists will compare.'
  - '`zcat <file> | grep -c ''''` counts the lines of a compressed page, and a page of exactly one line is a troff include rather than a page.'
solution: |
  cd /home/learner/lab/dg-t3
  W=/home/learner/lab/dg-t3
  T=$W/postgresql-18.6
  D=$T/doc/src/sgml
  M=/usr/share/postgresql/18/man
  TR='s/[[:space:]]+$//'
  cd $D
  
  echo "=== the man pages this node has" > $W/installed.txt
  for Z in 1 3 7; do
    printf "man%s  %s pages\n" "$Z" "$(ls $M/man$Z 2> /dev/null | grep -c '')" >> $W/installed.txt
  done
  printf "total %s  owned by %s and %s\n" "$(find $M -name '*.gz' | grep -c '')" "$(dpkg -S $M/man1/psql.1.gz 2> /dev/null | cut -d: -f1)" "$(dpkg -S $M/man1/initdb.1.gz 2> /dev/null | cut -d: -f1)" >> $W/installed.txt
  echo "--- the tree against the installation" >> $W/installed.txt
  for Z in 1 3 7; do
    grep -h -B2 "<manvolnum>$Z</manvolnum>" *.sgml ref/*.sgml | grep "<refentrytitle>" | sed "s|.*<refentrytitle>||; s|</refentrytitle>.*||; s|<[^>]*>||g" | sort -u > $W/t$Z.txt
    if [ "$Z" = 7 ]; then
      ls $M/man7 2> /dev/null | sed "s|\.7\.gz$||; s|_| |g" | sort -u > $W/m$Z.txt
    else
      ls $M/man$Z 2> /dev/null | sed "s|\.$Z\.gz$||" | sort -u > $W/m$Z.txt
    fi
    printf "section %s   in the tree %-4s installed %-4s tree only %-3s installed only %s\n" "$Z" "$(grep -c '' $W/t$Z.txt)" "$(grep -c '' $W/m$Z.txt)" "$(comm -23 $W/t$Z.txt $W/m$Z.txt | grep -c '')" "$(comm -13 $W/t$Z.txt $W/m$Z.txt | grep -c '')" >> $W/installed.txt
  done
  echo "--- the three differences" >> $W/installed.txt
  printf "section 1, in the tree and not installed: %s\n" "$(comm -23 $W/t1.txt $W/m1.txt | paste -sd" " -)" >> $W/installed.txt
  printf "section 7, installed and not a page of its own: %s\n" "$(comm -13 $W/t7.txt $W/m7.txt | paste -sd" " -)" >> $W/installed.txt
  printf "section 3, three of them: %s\n" "$(head -3 $W/t3.txt | paste -sd" " -)" >> $W/installed.txt
  printf "ecpg %s  pg_config %s  owned by %s\n" "$(command -v ecpg || echo MISSING)" "$(man -w pg_config 2> /dev/null || echo MISSING)" "$(dpkg -S /usr/share/man/man1/pg_config.1.gz 2> /dev/null | cut -d: -f1)" >> $W/installed.txt
  echo "--- the pages that are one line" >> $W/installed.txt
  for Z in 1 7; do
    N=""
    C=0
    for F in $M/man$Z/*.gz; do
      if [ "$(zcat $F | grep -c '')" = 1 ]; then
        C=$((C+1))
        N="$N $(basename $F .gz)"
      fi
    done
    printf "section %s   one line pages %s %s\n" "$Z" "$C" "$N" | sed -E "$TR" >> $W/installed.txt
  done
  
  echo "=== psql, as this node renders it" > $W/onepage.txt
  MANWIDTH=76 man psql 2> /dev/null | sed -n "1,12p" | expand -t 8 | sed -E "$TR" >> $W/onepage.txt
  echo "--- the troff it was built from" >> $W/onepage.txt
  zcat $M/man1/psql.1.gz | head -10 | expand -t 8 | cut -c1-86 >> $W/onepage.txt
  printf "troff lines psql %s  SELECT %s\n" "$(zcat $M/man1/psql.1.gz | grep -c '')" "$(zcat $M/man7/SELECT.7.gz | grep -c '')" >> $W/onepage.txt
  echo "--- and the source of that header" >> $W/onepage.txt
  sed -n "10,24p" ref/psql-ref.sgml | expand -t 4 | cut -c1-74 | sed -E "$TR" >> $W/onepage.txt
  echo "--- how man finds it, and the stub beside it" >> $W/onepage.txt
  ls -l /usr/share/man/man1/psql.1.gz | awk '{print $9, $10, $11}' >> $W/onepage.txt
  man -w psql >> $W/onepage.txt
  ls -l $M/man7/TABLE.7.gz $M/man7/SELECT.7.gz | awk '{print $5, $9}' >> $W/onepage.txt
  zcat $M/man7/TABLE.7.gz >> $W/onepage.txt
  
  echo "=== the two conventions written down" > $W/conventions.txt
  wc -l README.links README.non-ASCII | expand -t 8 >> $W/conventions.txt
  sed -n "41,54p" README.links | expand -t 8 | fold -w 76 | sed -E "$TR" >> $W/conventions.txt
  sed -n "13,23p" README.non-ASCII | expand -t 8 | fold -w 76 | sed -E "$TR" >> $W/conventions.txt
  echo "--- the stylesheets, and the ids that become file names" >> $W/conventions.txt
  wc -l *.xsl | expand -t 8 >> $W/conventions.txt
  grep -n "use.id.as.filename\|chunk.first.sections" stylesheet.xsl | expand -t 8 >> $W/conventions.txt
  grep -n 'id="sql-select"' ref/select.sgml >> $W/conventions.txt
  grep -n 'id="sql-createtable"' ref/create_table.sgml >> $W/conventions.txt
  grep -n 'id="functions-string"' func.sgml | head -1 >> $W/conventions.txt
  echo "--- and the editor settings the project ships" >> $W/conventions.txt
  ls $T/src/tools/editors | paste -sd" " - >> $W/conventions.txt
  grep -c "" $T/src/tools/editors/emacs.samples $T/src/tools/editors/vim.samples | sed "s|$T/||" | expand -t 8 >> $W/conventions.txt
  
  echo "=== how a change is proposed" > $W/process.txt
  wc -l problems.sgml | expand -t 8 >> $W/process.txt
  sed -n "30,40p" problems.sgml | sed 's/<[^>]*>//g' | grep -v "^ *$" | sed "s/^ *//" | fold -w 76 | sed -E "$TR" >> $W/process.txt
  grep -n "pgsql-bugs\|pgsql-docs" problems.sgml | expand -t 4 | cut -c1-86 >> $W/process.txt
  printf "commit_baseurl declared in %s and used %s times in the release notes\n" "$(grep -l commit_baseurl postgres.sgml)" "$(grep -c commit_baseurl release-18.sgml)" >> $W/process.txt
  echo "--- the other two engines" >> $W/process.txt
  for P in mysql mysqldump mysqladmin sqlite3; do
    printf "%-12s %s\n" "$P" "$(man -w $P 2> /dev/null || echo MISSING)" >> $W/process.txt
  done
  printf "man pages postgres %s  mysql %s  sqlite %s\n" "$(find $M -name '*.gz' | grep -c '')" "$(ls /usr/share/man/man1 | grep -c '^mysql')" "$(ls /usr/share/man/man1 | grep -c '^sqlite')" >> $W/process.txt
  zcat /usr/share/man/man1/mysql.1.gz | sed -n "2,7p" | expand -t 8 | cut -c1-80 >> $W/process.txt
  zcat /usr/share/man/man1/sqlite3.1.gz | sed -n "1,5p" | expand -t 8 | cut -c1-80 >> $W/process.txt
  printf "troff lines mysql %s  sqlite3 %s\n" "$(zcat /usr/share/man/man1/mysql.1.gz | grep -c '')" "$(zcat /usr/share/man/man1/sqlite3.1.gz | grep -c '')" >> $W/process.txt
  cd $W
  rm -f t1.txt t3.txt t7.txt m1.txt m3.txt m7.txt
  ls *.txt | paste -sd" " -
checks:
  - name: "the man pages this node has"
    run: cd /home/learner/lab/dg-t3 && test -s installed.txt && cat installed.txt
    expect: |
      === the man pages this node has
      man1  35 pages
      man3  0 pages
      man7  185 pages
      total 220  owned by postgresql-client-18 and postgresql-18
      --- the tree against the installation
      section 1   in the tree 38   installed 35   tree only 3   installed only 0
      section 3   in the tree 72   installed 0    tree only 72  installed only 0
      section 7   in the tree 183  installed 185  tree only 0   installed only 2
      --- the three differences
      section 1, in the tree and not installed: ecpg ld pg_config
      section 7, installed and not a page of its own: TABLE WITH
      section 3, three of them: SPI_commit SPI_connect SPI_copytuple
      ecpg MISSING  pg_config /usr/share/man/man1/pg_config.1.gz  owned by libpq-dev
      --- the pages that are one line
      section 1   one line pages 0
      section 7   one line pages 2  TABLE.7 WITH.7
  - name: "one page rendered, and in source"
    run: cd /home/learner/lab/dg-t3 && test -s onepage.txt && cat onepage.txt
    expect: |
      === psql, as this node renders it
      PSQL(1)                PostgreSQL 18.6 Documentation                PSQL(1)
      
      NAME
             psql - PostgreSQL interactive terminal
      
      SYNOPSIS
      
             psql [option...] [dbname [username]]
      
      DESCRIPTION
             psql is a terminal-based front-end to PostgreSQL. It enables you to
             type in queries interactively, issue them to PostgreSQL, and see the
      --- the troff it was built from
      '\" t
      .\"     Title: psql
      .\"    Author: The PostgreSQL Global Development Group
      .\" Generator: DocBook XSL Stylesheets vsnapshot <http://docbook.sf.net/>
      .\"      Date: 2026
      .\"    Manual: PostgreSQL 18.6 Documentation
      .\"    Source: PostgreSQL 18.6
      .\"  Language: English
      .\"
      .TH "PSQL" "1" "2026" "PostgreSQL 18.6" "PostgreSQL 18.6 Documentation"
      troff lines psql 5015  SELECT 2538
      --- and the source of that header
      
        <refmeta>
          <refentrytitle><application>psql</application></refentrytitle>
          <manvolnum>1</manvolnum>
          <refmiscinfo>Application</refmiscinfo>
        </refmeta>
      
        <refnamediv>
          <refname><application>psql</application></refname>
          <refpurpose>
            <productname>PostgreSQL</productname> interactive terminal
          </refpurpose>
        </refnamediv>
      
       <refsynopsisdiv>
      --- how man finds it, and the stub beside it
      /usr/share/man/man1/psql.1.gz -> /etc/alternatives/psql.1.gz
      /usr/share/postgresql/18/man/man1/psql.1.gz
      20327 /usr/share/postgresql/18/man/man7/SELECT.7.gz
      38 /usr/share/postgresql/18/man/man7/TABLE.7.gz
      .so man7/SELECT.7
  - name: "the two conventions, and the stylesheets"
    run: cd /home/learner/lab/dg-t3 && test -s conventions.txt && cat conventions.txt
    expect: |
      === the two conventions written down
        54 README.links
        38 README.non-ASCII
        92 total
      Guidelines
      ----------
      
      - For an internal link, if you want to supply text, use <link>, else
        <xref>.
      
      - Specific nouns like GUC variables, SQL commands, and contrib modules
        usually have xreflabels.
      
      - For an external link, use <ulink>, with or without link text.
      
      - xreflabels added to tags prevent the chapter/section for id's from being
        referenced;  only the xreflabel is accessible.  Therefore, use xreflabels
        only when linking is common, and chapter/section information is unneeded.
      We support several output formats:
      
      *  html (supports all Unicode characters)
      *  man (supports all Unicode characters)
      *  pdf (supports only Latin-1 characters)
      *  info
      
      While some output formatting tools support all Unicode characters,
      others only support Latin-1 characters.  Specifically, the PDF rendering
      engine can only display Latin-1 characters;  non-Latin-1 Unicode
      characters are displayed as "###".
      --- the stylesheets, and the ids that become file names
        134 stylesheet-common.xsl
        419 stylesheet-fo.xsl
        677 stylesheet-html-common.xsl
         24 stylesheet-html-nochunk.xsl
        226 stylesheet-man.xsl
        100 stylesheet-speedup-common.xsl
        345 stylesheet-speedup-xhtml.xsl
         97 stylesheet-text.xsl
        325 stylesheet.xsl
       2347 total
      14:<xsl:param name="use.id.as.filename" select="'1'"></xsl:param>
      16:<xsl:param name="chunk.first.sections" select="1"/>
      6:<refentry id="sql-select">
      6:<refentry id="sql-createtable">
      2455:  <sect1 id="functions-string">
      --- and the editor settings the project ships
      emacs.samples vim.samples
      src/tools/editors/emacs.samples:91
      src/tools/editors/vim.samples:17
  - name: "how a change is proposed"
    run: cd /home/learner/lab/dg-t3 && test -s process.txt && cat process.txt
    expect: |
      === how a change is proposed
      362 problems.sgml
      Identifying Bugs
      Before you report a bug, please read and re-read the
      documentation to verify that you can really do whatever it is you are
      trying. If it is not clear from the documentation whether you can do
      something or not, please report that too; it is a bug in the documentation.
      If it turns out that a program does something different from what the
      documentation says, that is a bug. That might include, but is not limited to
      ,
      299:   <email>pgsql-bugs@lists.postgresql.org</email>.
      309:   <email>pgsql-bugs@lists.postgresql.org</email> mailing list.
      315:   <literal>pgsql-bugs</literal>.  Security issues can be
      340:   is the documentation mailing list <email>pgsql-docs@lists.postgresql.org</email
      commit_baseurl declared in postgres.sgml and used 760 times in the release notes
      --- the other two engines
      mysql        /usr/share/man/man1/mysql.1.gz
      mysqldump    /usr/share/man/man1/mysqldump.1.gz
      mysqladmin   /usr/share/man/man1/mysqladmin.1.gz
      sqlite3      /usr/share/man/man1/sqlite3.1.gz
      man pages postgres 220  mysql 18  sqlite 1
      .\"     Title: mysql
      .\"    Author: [FIXME: author] [see http://docbook.sf.net/el/author]
      .\" Generator: DocBook XSL Stylesheets v1.79.1 <http://docbook.sf.net/>
      .\"      Date: 06/24/2026
      .\"    Manual: MySQL Database System
      .\"    Source: MySQL 8.4
      .\"                                      Hey, EMACS: -*- nroff -*-
      .\" First parameter, NAME, should be all caps
      .\" Second parameter, SECTION, should be 1-8, maybe w/ subsection
      .\" other parameters are allowed: see man(7), man(1)
      .TH SQLITE3 1 "Fri Aug 11 23:50:12 CET 2023"
      troff lines mysql 7049  sqlite3 161
```
