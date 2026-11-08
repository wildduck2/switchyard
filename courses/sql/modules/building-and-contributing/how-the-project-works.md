---
id: how-the-project-works
title: How the project works
objective: Read the project's own conventions for code, messages and commits, and see what a patch is expected to carry.
objectives:
  - Read the coding conventions and the error message style guide out of the tree.
  - Run the project's indenter, and prove the whole tree already matches it.
  - Read one commit's trailers and diff, then measure the same shape over two hundred commits.
  - Follow a commit into the release notes, and read the checklist and scripts that put it there.
---

Six lessons of this module have read the tree, built it, run both test suites,
read the manual and read the release notes. Every one of them read something
the project had already finished. This lesson is about the part that is not
finished: how a change gets into that tree in the first place.

The question is not an abstract one. If you have ever found a bug in this
server, or wanted a function that is not there, or been handed a patch by a
colleague and asked whether it is in a shape the project would take, then you
need to know three things: what the project requires of code, what it requires
of the message your code prints, and what it does with your change once you
send it. All three are written down, and all three are in the tarball you have
already unpacked. None of them is on a website.

That is the first finding of the lesson and it is worth stating plainly before
anything else. A project of this age could easily keep its conventions in a
wiki, where they would drift from the code and nobody would notice. This one
keeps them in `doc/src/sgml`, beside the manual, under the same version
control as the server, so a rule and the code it governs change in the same
commit or not at all. The consequence is that you can read the whole of the
project's process out of a directory on your disk, which is what this lesson
does.

There is a second half, and it needs something the tarball does not have. A
tarball is a snapshot: it has the files but not the history, and the history is
where the process is actually visible. One commit carries the name of the
person who wrote the change, the names of the people who reviewed it, the name
of the person who reported the problem, a link to the discussion, and the list
of branches it was applied to. None of that is in a file. So the lab clones
the repository as well, and the second half of the lesson reads two hundred
commits and counts what is in them.

## The lab

The folder holds two copies of 18.6. One is the tarball from the four previous
lessons, unpacked. The other is a shallow clone of the public repository,
deepened to two hundred commits so there is history to read.

```console runnable
$ cd /home/learner/lab/hw && ls -F && printf "tree %s MB   clone %s MB   commits %s\n" "$(du -sm postgresql-18.6 | cut -f1)" "$(du -sm pg/.git | cut -f1)" "$(cd pg && git rev-list --count HEAD)"
pg/
postgresql-18.6/
tree 155 MB   clone 43 MB   commits 201
```

A hundred and fifty five megabytes of tree against forty three megabytes of
clone, and two hundred and one commits of history. The clone's size is almost
all `.git`: the working tree inside it is the same files as the tarball.

```console runnable
$ cd /home/learner/lab/hw/pg && git describe --tags && git log -1 --format="%h %ad %s" --date=short && git rev-parse HEAD
REL_18_6
724edf9 2026-08-11 Stamp 18.6.
724edf9bde9d356724ad384a2e196edc3c9f80f7
```

`git describe` answers `REL_18_6`, which is the tag the 18.6 tarball was built
from, so the two copies in this folder are the same release and anything the
clone says about the tarball's files is true of them. The tip commit is called
`Stamp 18.6.` and is dated two days before the release. That is the last
commit of a release: somebody runs a script that writes the new version number
into the tree, commits it, and the tarball is built from there. The script has
a name and it is in the tree; the last section of the lesson reads it.

Nothing in this lesson starts a server. The course cluster keeps running
beside it and is never touched.

## The process, in the tree

Eleven files hold the whole of it.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && wc -l doc/src/sgml/sources.sgml doc/src/sgml/problems.sgml doc/src/sgml/docguide.sgml src/tools/RELEASE_CHANGES src/tools/pgindent/README src/tools/ci/README .cirrus.yml src/tools/git_changelog src/tools/add_commit_links.pl src/tools/version_stamp.pl src/tools/copyright.pl | expand -t 8
  1029 doc/src/sgml/sources.sgml
   362 doc/src/sgml/problems.sgml
   672 doc/src/sgml/docguide.sgml
   259 src/tools/RELEASE_CHANGES
   171 src/tools/pgindent/README
    95 src/tools/ci/README
    91 .cirrus.yml
   419 src/tools/git_changelog
   134 src/tools/add_commit_links.pl
   119 src/tools/version_stamp.pl
    75 src/tools/copyright.pl
  3426 total
```

Three and a half thousand lines, of which the biggest single piece is a
thousand-line chapter of the manual called `sources.sgml`. Two of the eleven
are short READMEs, three are Perl scripts that run at release time, and one -
`RELEASE_CHANGES` - is a checklist in plain text with no markup at all,
because it is not for you. It is for whoever is making the next release.

The scripts live in a directory worth knowing about.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && printf "entries under src/tools %s\n" "$(ls src/tools | grep -c '')" && ls src/tools | paste -sd" " - | fold -s -w 76 | sed "s/ *$//"
entries under src/tools 38
PerfectHash.pm RELEASE_CHANGES add_commit_links.pl ccsym
check_bison_recursion.pl ci codelines copyright.pl darwin_sysroot editors
find_badmacros find_meson find_static find_typedef gen_export.pl
gen_keywordlist.pl generate_editorconfig.py git-external-diff git_changelog
ifaddrs install_files make_ctags make_etags make_mkid mark_pgdllimport.pl
msvc_gendef.pl perlcheck pg_bsd_indent pgflex pginclude pgindent pgtest
rcgen testint128.c testwrap valgrind.supp version_stamp.pl win32tzlist.pl
```

Thirty eight entries under `src/tools`, and the names are a reasonable summary
of what a project this size needs that is not the server: an indenter, a
changelog generator, a copyright updater, a version stamper, editor settings,
tag-file builders for four different code browsers, a Perl-critic
configuration, and a handful of one-off scripts for finding bad macros and
unused static functions. This is the project's own tooling, shipped in the
tarball, so a packager or a contributor gets the same tools the committers use.

The chapter is called "PostgreSQL Coding Conventions" and it has four sections.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6/doc/src/sgml && grep -n "<sect1 id=" sources.sgml | expand -t 4
6:  <sect1 id="source-format">
89:  <sect1 id="error-message-reporting">
440:  <sect1 id="error-style-guide">
903:  <sect1 id="source-conventions">
```

Four `sect1` elements at lines 6, 89, 440 and 903: how to format source, how
to report an error from inside the server, how to word that error, and a
collection of conventions. The middle two are the bulk of the chapter and the
third one - the Error Message Style Guide, four hundred and sixty three lines
of it - is the longest. A project with four hundred and sixty three lines of
rules about the wording of error messages is telling you something about what
it thinks the error message is for.

## How the code is written

The first section is twenty five lines and it is almost entirely about
whitespace.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6/doc/src/sgml && sed -n "8,32p" sources.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref +linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
Source code formatting uses 4 column tab spacing, with tabs preserved
(i.e., tabs are not expanded to spaces). Each logical indentation level is
one additional tab stop.
Layout rules (brace positioning, etc.) follow BSD conventions. In
particular, curly braces for the controlled blocks of if, while, switch,
etc. go on their own lines.
Limit line lengths so that the code is readable in an 80-column window.
(This doesn't mean that you must never go past 80 columns. For instance,
breaking a long error message string in arbitrary places just to keep the
code within 80 columns is probably not a net gain in readability.)
To maintain a consistent coding style, do not use C++ style comments (//
comments). pgindent will replace them with /* ... */.
```

Four-column tabs, preserved rather than expanded. Braces on their own lines,
BSD style. Lines readable in an eighty-column window, with the explicit
concession that you may go past eighty when breaking the line would be worse.
And no `//` comments, with the reason given: `pgindent` will replace them with
`/* ... */` anyway.

That last clause is the one to notice, because it says the rule is enforced by
a program rather than by a reviewer. The rest of the section continues in the
same direction.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6/doc/src/sgml && sed -n "33,86p" sources.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref +linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
The preferred style for multi-line comment blocks is
/* * comment text begins here * and continues here */
Note that comment blocks that begin in column 1 will be preserved as-is by
pgindent, but it will re-flow indented comment blocks as though they were
plain text. If you want to preserve the line breaks in an indented block,
add dashes like this:
/*---------- * comment text begins here * and continues here *---------- */
While submitted patches do not absolutely have to follow these formatting
rules, it's a good idea to do so. Your code will get run through pgindent
before the next release, so there's no point in making it look nice under
some other set of formatting conventions. A good rule of thumb for patches
is make the new code look like the existing code around it.
The src/tools/editors directory contains sample settings files that can be
used with the Emacs, xemacs or vim editors to help ensure that they format
code according to these conventions.
If you'd like to run pgindent locally to help make your code match project
style, see the src/tools/pgindent directory.
The text browsing tools more and less can be invoked as:
more -x4 less -x4
to make them show tabs appropriately.
```

Two forms of multi-line comment, and the difference between them is what
`pgindent` does: a comment block starting in column 1 is preserved as-is, an
indented one is re-flowed as though it were plain text, and if you want to
keep your line breaks in an indented block you add a row of dashes, which the
indenter treats as a signal to leave the block alone.

Then two sentences that are the whole of the project's attitude to formatting.
Submitted patches do not absolutely have to follow these rules, because your
code will get run through `pgindent` before the next release, so there is no
point in making it look nice under some other set of conventions. And the rule
of thumb: make the new code look like the existing code around it.

The section ends with practical advice that dates the document pleasantly -
sample settings files for Emacs, xemacs and vim in `src/tools/editors`, and
`more -x4` and `less -x4` so a pager shows four-column tabs correctly.

One thing is worth saying out loud here. The project's source uses literal
tabs, and this course's lesson files contain none at all: every tab in every
block of output in this lesson has been expanded to spaces before it reached
the page. So when a block below shows an indented line, the file it came from
holds a tab there. That is not a difference of opinion about formatting; it is
a constraint of the medium, and it is worth knowing because it means you cannot
copy an indented line out of a lesson into a patch and expect `pgindent` to
leave it alone.

## How an error is raised

The second section is about one macro.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6/doc/src/sgml && sed -n "91,120p" sources.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref +linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
ereport elog Error, warning, and log messages generated within the server
code should be created using ereport, or its older cousin elog. The use of
this function is complex enough to require some explanation.
There are two required elements for every message: a severity level
(ranging from DEBUG to PANIC, defined in src/include/utils/elog.h) and a
primary message text. In addition there are optional elements, the most
common of which is an error identifier code that follows the SQL spec's
SQLSTATE conventions. ereport itself is just a shell macro that exists
mainly for the syntactic convenience of making message generation look like
a single function call in the C source code. The only parameter accepted
directly by ereport is the severity level. The primary message text and any
optional message elements are generated by calling auxiliary functions,
such as errmsg, within the ereport call.
```

Two required elements for every message - a severity level from `DEBUG` to
`PANIC`, and a primary message text - and then a list of optional ones, the
commonest being a SQLSTATE error code. The sentence that explains the shape is
the one about `ereport` being just a shell macro that exists mainly for the
syntactic convenience of making message generation look like a single function
call: the only thing `ereport` itself takes is the severity, and everything
else arrives by calling auxiliary functions such as `errmsg` inside the
`ereport` call.

That is abstract until you see one. Here is the one you have already met.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && grep -n "" src/backend/utils/adt/int.c | sed -n "861,875p" | expand -t 4
861:Datum
862:int4div(PG_FUNCTION_ARGS)
863:{
864:    int32       arg1 = PG_GETARG_INT32(0);
865:    int32       arg2 = PG_GETARG_INT32(1);
866:    int32       result;
867:
868:    if (arg2 == 0)
869:    {
870:        ereport(ERROR,
871:                (errcode(ERRCODE_DIVISION_BY_ZERO),
872:                 errmsg("division by zero")));
873:        /* ensure compiler realizes we mustn't reach the division (gcc bug) */
874:        PG_RETURN_NULL();
875:    }
```

`int4div` is integer division, and the lesson on building for development set
`backtrace_functions` to this exact function name and divided by zero to get a
backtrace out of the server's log. This is the source of that error. Lines 870
to 872 are the whole shape the manual just described: `ereport(ERROR, ...)`
takes the severity, and the error code and the message text arrive as calls to
`errcode` and `errmsg` inside it.

Two details in fifteen lines are worth a moment. The `errcode` is
`ERRCODE_DIVISION_BY_ZERO`, which is a macro generated at build time from
`src/backend/utils/errcodes.txt` - the same file the documentation build turned
into a table two lessons ago - so the SQLSTATE the client receives, the name
used in the C source and the row in the manual are all one list. And line 874
is a `PG_RETURN_NULL()` that can never run, with a comment saying it is there
to ensure the compiler realises the division must not be reached. `ereport` at
`ERROR` level does not return; the compiler cannot always be told that, so the
code satisfies it. That is the kind of thing you find in a mature codebase and
cannot infer from a manual.

## The Error Message Style Guide

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6/doc/src/sgml && printf "style guide lines %s  subsections %s\n" "$(sed -n '440,902p' sources.sgml | grep -c '')" "$(sed -n '440,902p' sources.sgml | grep -c '<title>')" && sed -n "440,902p" sources.sgml | grep -n "<title>" | sed "s/<[^>]*>//g" | sed "s/ *$//" | expand -t 4
style guide lines 463  subsections 25
2:   Error Message Style Guide
11:   What Goes Where
52:   Formatting
73:   Quotation Marks
94:   Use of Quotes
119:   Grammar and Punctuation
158:   Upper Case vs. Lower Case
174:   Avoid Passive Voice
190:   Present vs. Past Tense
230:   Type of the Object
244:   Brackets
259:   Assembling Error Messages
280:   Reasons for Errors
295:   Function Names
327:   Tricky Words to Avoid
330:    Unable
338:    Bad
347:    Illegal
355:    Unknown
369:    Find vs. Exists
381:    May vs. Can vs. Might
393:    Contractions
401:    Non-negative
413:   Proper Spelling
453:   Localization
```

Four hundred and sixty three lines and twenty five subsections. Read the titles
as a list and they are a style manual: what goes where, formatting, quotation
marks, grammar and punctuation, upper case against lower case, passive voice,
tense, brackets, how to assemble a message out of parts, how to state reasons,
whether to name functions, a section of eight tricky words to avoid, spelling,
and localization.

The first one sets the terms for all of it.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6/doc/src/sgml && sed -n "451,490p" sources.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref +linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
The primary message should be short, factual, and avoid reference to
implementation details such as specific function names. Short means should
fit on one line under normal conditions. Use a detail message if needed to
keep the primary message short, or if you feel a need to mention
implementation details such as the particular system call that failed. Both
primary and detail messages should be factual. Use a hint message for
suggestions about what to do to fix the problem, especially if the
suggestion might not always be applicable.
For example, instead of:
IpcMemoryCreate: shmget(key=%d, size=%u, 0%o) failed: %m (plus a long
addendum that is basically a hint)
write:
Primary: could not create shared memory segment: %m Detail: Failed syscall
was shmget(key=%d, size=%u, 0%o). Hint: The addendum, written as a complete
sentence.
Rationale: keeping the primary message short helps keep it to the point,
and lets clients lay out screen space on the assumption that one line is
enough for error messages. Detail and hint messages can be relegated to a
verbose mode, or perhaps a pop-up error-details window. Also, details and
hints would normally be suppressed from the server log to save space.
Reference to implementation details is best avoided since users aren't
expected to know the details.
```

Three parts to a message, with a job each: a primary message that is short and
factual and fits on one line, a detail message for the implementation facts
you could not fit, and a hint for what to do about it. The example is the
argument. Instead of `IpcMemoryCreate: shmget(key=%d, size=%u, 0%o) failed: %m`
with a long addendum, you write three fields: `could not create shared memory
segment: %m`, then `Failed syscall was shmget(...)`, then a hint written as a
complete sentence.

The rationale is given, and it is not aesthetic. Keeping the primary message
short lets clients lay out screen space on the assumption that one line is
enough; detail and hint can be relegated to a verbose mode or a pop-up, and
are normally suppressed from the server log to save space. That is a user
interface decision taken in the server's C code, and it is why `\set VERBOSITY
verbose` in psql shows you more than the one line you usually get.

Two subsections are about grammar, and both give their reasons.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6/doc/src/sgml && sed -n "613,668p" sources.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref +linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
Avoid Passive Voice
Use the active voice. Use complete sentences when there is an acting
subject (A could not do B). Use telegram style without subject if the
subject would be the program itself; do not use I for the program.
Rationale: The program is not human. Don't pretend otherwise.
Present vs. Past Tense
Use past tense if an attempt to do something failed, but could perhaps
succeed next time (perhaps after fixing some problem). Use present tense if
the failure is certainly permanent.
There is a nontrivial semantic difference between sentences of the form:
could not open file "%s": %m
and:
cannot open file "%s"
The first one means that the attempt to open the file failed. The message
should give a reason, such as disk full or file doesn't exist. The past
tense is appropriate because next time the disk might not be full anymore
or the file in question might exist.
The second form indicates that the functionality of opening the named file
does not exist at all in the program, or that it's conceptually impossible.
The present tense is appropriate because the condition will persist
indefinitely.
Rationale: Granted, the average user will not be able to draw great
conclusions merely from the tense of the message, but since the language
provides us with a grammar we should use it correctly.
```

Use the active voice, with complete sentences when there is an acting subject,
telegram style without a subject when the subject would be the program itself,
and never `I` for the program. The rationale is four words long: the program is
not human, do not pretend otherwise.

Then tense, which is the most useful paragraph in the chapter for anybody who
reads logs. `could not open file "%s": %m` and `cannot open file "%s"` are not
stylistic variants: the first means an attempt failed and might succeed next
time, which is why it should carry a reason like a full disk, and the second
means the functionality does not exist at all or is conceptually impossible.
Past tense for the first, present for the second. Once you know the project
enforces that, the tense of a message you have never seen before tells you
whether to retry it.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6/doc/src/sgml && sed -n "766,807p" sources.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref +linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
Tricky Words to Avoid
Unable
Unable is nearly the passive voice. Better use cannot or could not, as
appropriate.
Bad
Error messages like bad result are really hard to interpret intelligently.
It's better to write why the result is bad, e.g., invalid format.
Illegal
Illegal stands for a violation of the law, the rest is invalid. Better yet,
say why it's invalid.
Unknown
Try to avoid unknown. Consider error: unknown response. If you don't know
what the response is, how do you know it's erroneous? Unrecognized is often
a better choice. Also, be sure to include the value being complained of.
BAD: unknown node type BETTER: unrecognized node type: 42
```

Eight tricky words, four of them read here. `unable` is nearly the passive
voice, so use `cannot` or `could not`. `bad` is hard to interpret
intelligently, so write why it is bad. `illegal` stands for a violation of the
law and the rest is `invalid`. And `unknown` gets the sharpest note: consider
`error: unknown response` - if you do not know what the response is, how do you
know it is erroneous? `unrecognized` is often a better choice, and be sure to
include the value being complained of, with the example given as `BAD: unknown
node type` against `BETTER: unrecognized node type: 42`.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6/doc/src/sgml && sed -n "820,851p" sources.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref +linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
May vs. Can vs. Might
May suggests permission (e.g., "You may borrow my rake."), and has little
use in documentation or error messages. Can suggests ability (e.g., "I can
lift that log."), and might suggests possibility (e.g., "It might rain
today."). Using the proper word clarifies meaning and assists translation.
Contractions
Avoid contractions, like can't; use cannot instead.
Non-negative
Avoid non-negative as it is ambiguous about whether it accepts zero. It's
better to use greater than zero or greater than or equal to zero.
```

May, can and might, with three examples that settle the matter - permission,
ability, possibility - and the note that using the proper word assists
translation, which is the reason a project with a hundred-odd translators
cares. No contractions. And `non-negative` is banned for being ambiguous about
zero, with `greater than zero` or `greater than or equal to zero` instead.

That last one is a good test of whether a style guide is real. Nobody writes a
rule about the word `non-negative` unless somebody has been confused by it.
## The indenter

The formatting section said a program enforces the rules. This is the program.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && sed -n "1,10p" src/tools/pgindent/README
pgindent'ing the PostgreSQL source tree
=======================================

pgindent is used to maintain uniform layout style in our C and Perl code,
and should be run for every commit. There are additional code beautification
tasks which should be performed at least once per release cycle.

You might find this blog post interesting:
http://adpgtech.blogspot.com/2015/05/running-pgindent-on-non-core-code-or.html
```

Two sentences of README carry the policy: `pgindent` maintains uniform layout
style in the C and Perl code and should be run for every commit, and there are
additional beautification tasks performed at least once per release cycle. So
the formatting is not a convention somebody remembers, it is a step in the
commit procedure.

The prerequisites are where it gets interesting.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && sed -n "12,28p" src/tools/pgindent/README
PREREQUISITES:

1) Install pg_bsd_indent in your PATH.  Its source code is in the
   sibling directory src/tools/pg_bsd_indent; see the directions
   in that directory's README file.

2) Install perltidy.  Please be sure it is version 20230309 (older and newer
   versions make different formatting choices, and we want consistency).
   You can get the correct version from
   https://cpan.metacpan.org/authors/id/S/SH/SHANCOCK/
   To install, follow the usual install process for a Perl module
   ("man perlmodinstall" explains it).  Or, if you have cpan installed,
   this should work:
   cpan SHANCOCK/Perl-Tidy-20230309.tar.gz
   Or if you have cpanm installed, you can just use:
   cpanm https://cpan.metacpan.org/authors/id/S/SH/SHANCOCK/Perl-Tidy-20230309.tar.gz
```

Two of them. Install `pg_bsd_indent`, whose source is in the sibling directory
`src/tools/pg_bsd_indent` - the project ships its own fork of the BSD indenter
because no packaged indenter formats C the way this code is formatted. And
install `perltidy`, and please be sure it is version 20230309, because older
and newer versions make different formatting choices and we want consistency.

A pinned formatter version with the reason beside it is a small thing that
solves a real problem. If two committers run different `perltidy` versions,
every Perl file either of them touches gets reformatted to that version's
taste, and the next commit by the other one reformats it back. The README then
gives three ways to get the exact version, including the CPAN distribution file
name, so there is no guessing.

What the indenter reads is four files.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && wc -l src/tools/pgindent/typedefs.list src/tools/pgindent/exclude_file_patterns src/tools/pgindent/perltidyrc src/tools/perlcheck/perlcriticrc src/tools/pgindent/pgindent | expand -t 8 && sed -n "1,6p" src/tools/pgindent/typedefs.list | paste -sd" " - && sed -n "1,8p" src/tools/pgindent/exclude_file_patterns
 4346 src/tools/pgindent/typedefs.list
   65 src/tools/pgindent/exclude_file_patterns
   17 src/tools/pgindent/perltidyrc
   39 src/tools/perlcheck/perlcriticrc
  449 src/tools/pgindent/pgindent
 4916 total
ACCESS_ALLOWED_ACE ACL ACL_SIZE_INFORMATION AFFIX ASN1_INTEGER ASN1_OBJECT
# List of filename patterns to exclude from pgindent runs
#
# These contain assembly code that pgindent tends to mess up.
src/include/storage/s_lock\.h$
src/include/port/atomics/
#
# These contain C++ constructs that confuse pgindent.
src/include/jit/llvmjit\.h$
```

The big one is `typedefs.list` at four thousand three hundred and forty six
lines, which exists because C cannot be formatted correctly without knowing
which identifiers are type names - `(foo) * bar` is a multiplication or a cast
depending on whether `foo` is a type. The first six entries make the point
about where the list comes from: `ACCESS_ALLOWED_ACE` and
`ACL_SIZE_INFORMATION` are Windows types, and `ASN1_INTEGER` and `ASN1_OBJECT`
are OpenSSL's. The list is harvested from the object files built on the
project's own build farm across every supported platform, which is why it has
Windows types in it on a Linux machine.

Then sixty five lines of filename patterns to exclude, and the comments say
why each group is excluded: files containing assembly code that `pgindent`
tends to mess up, and files containing C++ constructs that confuse it. Then
seventeen lines of `perltidy` options and thirty nine of `perlcritic`
configuration.

What this node actually has is half of it.

```console runnable
$ for P in pgindent pg_bsd_indent perltidy perlcritic; do printf "%-16s %s\n" "$P" "$(command -v $P || echo MISSING)"; done
pgindent         /usr/local/bin/pgindent
pg_bsd_indent    /usr/local/bin/pg_bsd_indent
perltidy         MISSING
perlcritic       MISSING
```

`pgindent` and `pg_bsd_indent` are both present, because the packaged
`postgresql-18` and `postgresql-client-18` install them into the versioned
`bindir` and `postgresql-common` puts them on the path. `perltidy` and
`perlcritic` are missing, which means the Perl half of the formatting cannot be
checked here. That is fine for this lesson - the C half is the half with
four thousand typedefs and a forked indenter in it - but it is worth knowing
which half you can run.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && ls src/tools/perlcheck && cat src/tools/pgindent/perltidyrc
find_perl_files
perlcriticrc
pgperlcritic
pgperlsyncheck
--add-whitespace
--backup-and-modify-in-place
--backup-file-extension=/
--delete-old-whitespace
--entab-leading-whitespace=4
--keep-old-blank-lines=2
--maximum-line-length=78
--nooutdent-long-comments
--nooutdent-long-quotes
--nospace-for-semicolon
--opening-brace-on-new-line
--output-line-ending=unix
--paren-tightness=2
--paren-vertical-tightness=2
--paren-vertical-tightness-closing=2
--noblanks-before-comments
--valign-exclusion-list=", = => =~ |= || && if or qw unless"
```

Four files under `src/tools/perlcheck`, two of them wrappers that run
`perlcritic` and a syntax check over every Perl file in the tree. And then
`perltidyrc`, which is worth reading as a list because every line is a
decision: tabs in leading whitespace at four columns
(`--entab-leading-whitespace=4`), a maximum line length of seventy eight, the
opening brace on a new line, Unix line endings regardless of platform, and an
exclusion list for vertical alignment that names the operators Perl code
should not have aligned into columns. The C rules and the Perl rules are the
same rules expressed in two tools' option languages.

## Running it

`pgindent` has a small interface and three of its options matter.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && pgindent --help 2>&1 | expand -t 8
Usage:
pgindent [OPTION]... [FILE|DIR]...
Options:
        --help                  show this message and quit
        --commit=gitref         use files modified by the named commit
        --typedefs=FILE         file containing a list of typedefs
        --list-of-typedefs=STR  string containing typedefs, space separated
        --excludes=PATH         file containing list of filename patterns to ignore
        --indent=PATH           path to pg_bsd_indent program
        --diff                  show the changes that would be made
        --check                 exit with status 2 if any changes would be made
The --excludes and --commit options can be given more than once.
```

`--typedefs=FILE` is the list it cannot work without. `--diff` shows the
changes that would be made without making them. `--check` exits with status 2
if any changes would be made, which is what a pre-commit hook or a CI job
calls. And `--commit=gitref` takes the files modified by a named commit, which
is how you indent exactly the files your own change touched and nothing else.

Here is a file that breaks nearly every rule in the formatting section.

```console runnable
$ mkdir -p /home/learner/lab/hw/fmt && cd /home/learner/lab/hw/fmt && printf '#include "postgres.h"\nstatic int\nmy_function(int a,int b) {\n    int result;\n    if(a>b) {\nresult = a-b;\n    } else {\n        result=b-a;\n    }\n    for (int i=0;i<10;i++) result += i;\n    return result;\n}\n' > bad.c && cat bad.c
#include "postgres.h"
static int
my_function(int a,int b) {
    int result;
    if(a>b) {
result = a-b;
    } else {
        result=b-a;
    }
    for (int i=0;i<10;i++) result += i;
    return result;
}
```

The brace is on the wrong line, there is no space after the comma or around the
operators, `if(a>b)` has no space before its parenthesis, one line is not
indented at all, and the `for` body is on the same line as the `for`. Ask what
would change.

```console runnable
$ cd /home/learner/lab/hw/fmt && cp bad.c keep.c && pgindent --typedefs=/home/learner/lab/hw/postgresql-18.6/src/tools/pgindent/typedefs.list --diff bad.c | sed -e "1s|.*|--- ./bad.c|" -e "2s|.*|+++ (pgindent temporary file)|" | expand -t 4 | sed "s/ *$//"
--- ./bad.c
+++ (pgindent temporary file)
@@ -1,12 +1,18 @@
 #include "postgres.h"
 static int
-my_function(int a,int b) {
-    int result;
-    if(a>b) {
-result = a-b;
-    } else {
-        result=b-a;
-    }
-    for (int i=0;i<10;i++) result += i;
-    return result;
+my_function(int a, int b)
+{
+   int         result;
+
+   if (a > b)
+   {
+       result = a - b;
+   }
+   else
+   {
+       result = b - a;
+   }
+   for (int i = 0; i < 10; i++)
+       result += i;
+   return result;
 }
```

A unified diff of the whole function. The right-hand side is the project's
style: a space after the comma in the parameter list, the opening brace of the
function on its own line, the local declaration aligned into a column, a blank
line after the declarations, spaces around every operator, the `if` and `else`
braces each on their own line, and the single-statement `for` body moved to its
own indented line.

Note what the indenter did not do. It did not remove the braces around the
single statements inside the `if` and `else`, and it did not join or split any
statement. `pgindent` is a formatter, not a linter: it decides where the
whitespace and the line breaks go and leaves the code alone.

```console runnable
$ cd /home/learner/lab/hw/fmt && pgindent --typedefs=/home/learner/lab/hw/postgresql-18.6/src/tools/pgindent/typedefs.list --check bad.c; echo "[pgindent --check exit $?]"
[pgindent --check exit 2]
```

Status 2, which is the answer `--check` gives when the file is not in project
form. A CI job that runs `pgindent --check` over a patch's files and fails on
2 is the whole of an automated formatting gate.

Now run it for real.

```console runnable
$ cd /home/learner/lab/hw/fmt && pgindent --typedefs=/home/learner/lab/hw/postgresql-18.6/src/tools/pgindent/typedefs.list bad.c && expand -t 4 bad.c
#include "postgres.h"
static int
my_function(int a, int b)
{
    int         result;

    if (a > b)
    {
        result = a - b;
    }
    else
    {
        result = b - a;
    }
    for (int i = 0; i < 10; i++)
        result += i;
    return result;
}
```

The file is rewritten in place and is now in exactly the shape the diff
promised. Ask again.

```console runnable
$ cd /home/learner/lab/hw/fmt && pgindent --typedefs=/home/learner/lab/hw/postgresql-18.6/src/tools/pgindent/typedefs.list --check bad.c; echo "[pgindent --check exit $?]"
[pgindent --check exit 0]
```

Status 0. The second `--check` costs nothing and is the useful habit: run the
indenter, then ask whether anything is left.

The question that follows is whether the tree itself passes. It would be
embarrassing if it did not.

```console runnable
$ cd /home/learner/lab/hw/fmt && cp /home/learner/lab/hw/postgresql-18.6/src/backend/utils/adt/int.c one.c && pgindent --typedefs=/home/learner/lab/hw/postgresql-18.6/src/tools/pgindent/typedefs.list --check one.c; echo "[a file from the tree: exit $?]"
[a file from the tree: exit 0]
```

Status 0 for `src/backend/utils/adt/int.c` - the file the `ereport` came out
of - copied out of the tarball and checked without being touched. One file is
an anecdote, so do it properly.

```console runnable
$ cd /home/learner/lab/hw/fmt && N=0 && D=0 && for F in $(cd /home/learner/lab/hw/postgresql-18.6 && ls src/backend/utils/adt/*.c src/backend/access/heap/*.c src/bin/psql/*.c src/backend/commands/*.c); do cp /home/learner/lab/hw/postgresql-18.6/$F x.c; pgindent --typedefs=/home/learner/lab/hw/postgresql-18.6/src/tools/pgindent/typedefs.list x.c 2>/dev/null; N=$((N+1)); cmp -s /home/learner/lab/hw/postgresql-18.6/$F x.c || { D=$((D+1)); echo "differs: $F"; }; done; printf "c files reindented %s  differing from the tree %s\n" "$N" "$D"
c files reindented 189  differing from the tree 0
```

A hundred and eighty nine C files from four subsystems - the type and function
implementations under `utils/adt`, the heap access method, psql, and the
command implementations - reindented one at a time and compared with the
originals. Nought differ.

That number is the point of the whole section. The formatting rules are not
aspirational and they are not checked by eye: every C file in the tree is
already byte for byte what `pgindent` produces from it, which means a patch
that is not will show up as a diff the moment anybody runs the indenter, and
means the reviewer never has to mention whitespace. Four thousand typedefs, a
forked indenter and a pinned `perltidy` version buy exactly one thing, and it
is that nought.

## The continuous integration

Formatting is checked by a program you can run. Correctness is checked by
programs you cannot, because they run on nine platforms you do not have.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && sed -n "1,22p" src/tools/ci/README
Postgres Continuous Integration (CI)
====================================

Postgres has two forms of CI:

1) All supported branches in the main postgres repository are continuously
   tested via the buildfarm. As this covers only the main repository, it
   cannot be used during development of features.

   For details see https://buildfarm.postgresql.org/

2) For not yet merged development work, CI can be enabled for some git hosting
   providers. This allows developers to test patches on a number of platforms
   before they are merged (or even submitted).


Configuring CI on personal repositories
=======================================

Currently postgres contains CI support utilizing cirrus-ci. cirrus-ci
currently is only available for github.
```

Two forms of CI, and the distinction is the useful part. All supported branches
in the main repository are continuously tested by the buildfarm - a fleet of
machines volunteered by community members, each building and testing one
configuration - but the buildfarm only covers the main repository, so it cannot
be used while you are developing a feature. For not yet merged work, CI can be
enabled for some git hosting providers, and currently that means cirrus-ci,
and cirrus-ci currently is only available for github.

So the answer to "how do I test my patch on Windows" is: push your branch to a
GitHub fork and let the project's own CI configuration build it there. The
configuration is in the tree.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && wc -l .cirrus.yml .cirrus.star .cirrus.tasks.yml | expand -t 8
   91 .cirrus.yml
  143 .cirrus.star
  962 .cirrus.tasks.yml
 1196 total
```

Three files and twelve hundred lines. That is more structure than a CI
configuration usually needs, and the first file explains why.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && sed -n "1,24p" .cirrus.yml | sed "s/ *$//"
# CI configuration file for CI utilizing cirrus-ci.org
#
# For instructions on how to enable the CI integration in a repository and
# further details, see src/tools/ci/README
#
#
# The actual CI tasks are defined in .cirrus.tasks.yml. To make the compute
# resources for CI configurable on a repository level, the "final" CI
# configuration is the combination of:
#
# 1) the contents of this file
#
# 2) computed environment variables
#
#    Used to enable/disable tasks based on the execution environment. See
#    .cirrus.star: compute_environment_vars()
#
# 3) if defined, the contents of the file referenced by the, repository
#    level, REPO_CI_CONFIG_GIT_URL variable (see
#    https://cirrus-ci.org/guide/programming-tasks/#fs for the accepted
#    format)
#
#    This allows running tasks in a different execution environment than the
#    default, e.g. to have sufficient resources for cfbot.
```

The final configuration is a combination of three things: the contents of this
file, a set of computed environment variables, and - if the repository defines
`REPO_CI_CONFIG_GIT_URL` - the contents of a file that variable points at.
The last one exists so a repository can run the tasks in a different execution
environment with more resources, and the comment names the case it was built
for: cfbot, the project's own bot that takes every patch posted to the mailing
list and builds it.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && grep -nE "^[a-z_]+:|_task_template:" .cirrus.yml | expand -t 4 | cut -c1-76
31:env:
43:cirrus_community_vm_template: &cirrus_community_vm_template
52:default_linux_task_template: &linux_task_template
58:default_freebsd_task_template: &freebsd_task_template
63:default_netbsd_task_template: &netbsd_task_template
68:default_openbsd_task_template: &openbsd_task_template
74:default_windows_task_template: &windows_task_template
81:default_macos_task_template: &macos_task_template
```

The entry file itself is mostly machine definitions: an environment block and
seven YAML anchors, one per platform family, each describing the kind of
machine that platform's tasks run on. They are anchors rather than tasks so
that a repository with different resources can override them in one place.

The computed half is a Starlark script.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && grep -nE "^def |^    return|load\(|^# " .cirrus.star | expand -t 4 | cut -c1-76
10:load("cirrus", "env", "fs", "re", "yaml")
13:def main():
40:# Computed environment variables start here
44:# Computed environment variables end here
63:    return output
66:def compute_environment_vars():
124:    return cenv
127:def config_from(config_src):
136:# contents of config file `{0}` start here
140:# contents of config file `{0}` end here
143:    return config_fmt.format(config_src, config_contents)
```

A hundred and forty three lines with three functions. `main` assembles the
configuration, `compute_environment_vars` produces the variables, and
`config_from` reads a file and wraps it in marker comments so the final
configuration says where each part came from. Starlark is a Python-like
configuration language with no I/O of its own; the `load("cirrus", ...)` line
is where it gets `env`, `fs`, `re` and `yaml` from the CI service.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && printf "starlark lines %s  operating systems %s  manual-trigger tasks %s  ci helper scripts %s\n" "$(grep -c '' .cirrus.star)" "$(sed -n '97,107p' .cirrus.star | grep -c ",")" "$(sed -n '76p' .cirrus.star | tr "," "\n" | grep -c '')" "$(ls src/tools/ci | grep -c '')" && ls src/tools/ci | paste -sd" " -
starlark lines 143  operating systems 9  manual-trigger tasks 3  ci helper scripts 5
README ci_macports_packages.sh cores_backtrace.sh gcp_ram_disk.sh pg_ci_base.conf
```

Nine operating systems, three manual-trigger tasks, five helper scripts under
`src/tools/ci` - one of which, `cores_backtrace.sh`, exists to turn a core file
left by a crashed test into a backtrace in the CI log, because on somebody
else's machine that log is all you get.

The first thing the script computes is which tasks cost too much to run by
default.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && sed -n "69,86p" .cirrus.star | expand -t 4 | fold -w 78 | sed "s/ *$//"
    ###
    # Some tasks are manually triggered by default because they might use too
    # many resources for users of free Cirrus credits, but they can be
    # triggered automatically by naming them in an environment variable e.g.
    # REPO_CI_AUTOMATIC_TRIGGER_TASKS="task_name other_task" under "Repository
    # Settings" on Cirrus CI's website.

    default_manual_trigger_tasks = ['mingw', 'netbsd', 'openbsd']

    repo_ci_automatic_trigger_tasks = env.get('REPO_CI_AUTOMATIC_TRIGGER_TASKS
', '')
    for task in default_manual_trigger_tasks:
        name = 'CI_TRIGGER_TYPE_' + task.upper()
        if repo_ci_automatic_trigger_tasks.find(task) != -1:
            value = 'automatic'
        else:
            value = 'manual'
        cenv[name] = value
    ###
```

Three task names - `mingw`, `netbsd`, `openbsd` - are manual by default
because they might use too many resources for users of free Cirrus credits,
and a repository can name them in `REPO_CI_AUTOMATIC_TRIGGER_TASKS` to get
them automatically. The whole loop is eight lines and it sets one variable per
task to either `automatic` or `manual`.

The second thing it computes is the one worth remembering.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && sed -n "88,122p" .cirrus.star | expand -t 4 | fold -w 78 | sed "s/ *$//"
    ###
    # Parse "ci-os-only:" tag in commit message and set
    # CI_{$OS}_ENABLED variable for each OS

    # We want to disable SanityCheck if testing just a specific OS. This
    # shortens push-wait-for-ci cycle time a bit when debugging operating
    # system specific failures. Just treating it as an OS in that case
    # suffices.

    operating_systems = [
      'compilerwarnings',
      'freebsd',
      'linux',
      'macos',
      'mingw',
      'netbsd',
      'openbsd',
      'sanitycheck',
      'windows',
    ]
    commit_message = env.get('CIRRUS_CHANGE_MESSAGE')
    match_re = r"(^|.*\n)ci-os-only: ([^\n]+)($|\n.*)"

    # re.match() returns an array with a tuple of (matched-string, match_1, ..
.)
    m = re.match(match_re, commit_message)
    if m and len(m) > 0:
        os_only = m[0][2]
        os_only_list = re.split(r'[, ]+', os_only)
    else:
        os_only_list = operating_systems

    for os in operating_systems:
        os_enabled = os in os_only_list
        cenv['CI_{0}_ENABLED'.format(os.upper())] = os_enabled
    ###
```

The script reads your commit message. `CIRRUS_CHANGE_MESSAGE` is the message
of the commit being built; the regular expression looks for a line beginning
`ci-os-only:` and, if it finds one, splits the rest of that line on commas and
spaces and treats the result as the list of operating systems to enable. If
there is no such line, every operating system is enabled. Either way, the
script sets `CI_LINUX_ENABLED`, `CI_WINDOWS_ENABLED` and so on, one per entry
in a list of nine.

So `ci-os-only: linux` in a commit message gives you one platform instead of
nine. The comment says why you would want that: it shortens the
push-wait-for-CI cycle a bit when debugging operating system specific
failures. `sanitycheck` is in the list of nine for the same reason - treating
it as an operating system means it can be turned off too.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && printf "task blocks %s  only_if gates %s\n" "$(grep -c '^task:' .cirrus.tasks.yml)" "$(grep -c '^  only_if:' .cirrus.tasks.yml)" && grep -nE "^ *name: |^ *only_if: " .cirrus.tasks.yml | expand -t 4 | cut -c1-76
task blocks 8  only_if gates 6
69:  name: SanityCheck
147:  name: FreeBSD - Meson
173:  only_if: $CI_FREEBSD_ENABLED
267:      only_if: $CI_NETBSD_ENABLED
286:      only_if: $CI_OPENBSD_ENABLED
424:  only_if: $CI_LINUX_ENABLED
591:  name: macOS - Sequoia - Meson
631:  only_if: $CI_MACOS_ENABLED
719:  name: Windows - Server 2022, VS 2019 - Meson & ninja
737:  only_if: $CI_WINDOWS_ENABLED
770:  name: Windows - Server 2022, MinGW64 - Meson
776:  only_if: $CI_MINGW_ENABLED
826:  name: CompilerWarnings
832:  only_if: $CI_COMPILERWARNINGS_ENABLED
```

Eight task blocks and six `only_if` gates, and the names are the platform
matrix: a SanityCheck, FreeBSD, NetBSD and OpenBSD, Linux, macOS Sequoia,
Windows under Visual Studio 2019, Windows under MinGW64, and a
CompilerWarnings task whose job is to build with several compilers and fail on
any new warning. Six gates for eight tasks leaves two unaccounted for, and
both have an explanation.

The first is SanityCheck, which is gated by a different keyword.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && sed -n "71,76p" .cirrus.tasks.yml | expand -t 2 | fold -w 78 | sed "s/ *$//"
  # If a specific OS is requested, don't run the sanity check. This shortens
  # push-wait-for-ci cycle time a bit when debugging operating system specific
  # failures. Uses skip instead of only_if, as cirrus otherwise warns about
  # only_if conditions not matching.
  skip: $CI_SANITYCHECK_ENABLED == false
```

`skip:` rather than `only_if:`, and the comment gives the reason in two parts.
The behaviour wanted is the same - do not run the sanity check when a specific
OS was requested - but `only_if` is used by cirrus to decide whether a task
exists at all, and a condition that does not match makes it warn. `skip` makes
the task exist and do nothing. That is the kind of detail nobody writes down
unless they hit it.

The second is the NetBSD and OpenBSD pair, which are not two tasks.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && printf "depends_on lines %s  matrix blocks %s  skip lines %s\n" "$(grep -c '^  depends_on:' .cirrus.tasks.yml)" "$(grep -c '^  matrix:' .cirrus.tasks.yml)" "$(grep -c '^  skip:' .cirrus.tasks.yml)" && grep -nE "^  (depends_on|matrix|skip):" .cirrus.tasks.yml | expand -t 4
depends_on lines 7  matrix blocks 2  skip lines 1
75:  skip: $CI_SANITYCHECK_ENABLED == false
172:  depends_on: SanityCheck
247:  depends_on: SanityCheck
263:  matrix:
423:  depends_on: SanityCheck
458:  matrix:
630:  depends_on: SanityCheck
736:  depends_on: SanityCheck
775:  depends_on: SanityCheck
831:  depends_on: SanityCheck
```

One `matrix:` block at line 263 holds both of them, each with its own
`only_if`, so one task definition produces two builds. There is a second
`matrix:` inside the Linux task at 458, which is how one task runs the Linux
build under more than one configuration.

And the last line of that output is the shape of the whole pipeline: seven
`depends_on: SanityCheck` lines, one for every task that is not SanityCheck.
Nothing builds on nine platforms until the cheap check on one has passed,
which is the same economy as `make check` running the setup test before
anything else.
## One commit, in full

Everything so far is a rule in a file. A commit is the rules applied, and one
commit carries more process than any document in the tree. This is the one the
previous lesson's release notes entry pointed at.

```console runnable
$ cd /home/learner/lab/hw/pg && git log -1 --format="commit   %H%nauthored %ad by %an%ncommitted %cd by %cn" --date=short 71ca694c73cd1a808a393b2d5076e0518404468e | iconv -f UTF-8 -t ASCII//TRANSLIT
commit   71ca694c73cd1a808a393b2d5076e0518404468e
authored 2026-08-10 by Nathan Bossart
committed 2026-08-10 by Noah Misch
```

Two people and two dates. The commit was authored by Nathan Bossart and
committed by Noah Misch, on the same day. Git records both separately, and in
this project they are usually different people, because a patch is written by
a contributor and applied by a committer. There are a few dozen committers and
several hundred contributors; the distinction is the project's entire
permissions model and it is visible in every commit.

```console runnable
$ cd /home/learner/lab/hw/pg && git log -1 --format=%B 71ca694c73cd1a808a393b2d5076e0518404468e | iconv -f UTF-8 -t ASCII//TRANSLIT | sed -E "s/<[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+>/<email>/g" | sed "s/ *$//"
psql: Don't do backquote expansion in \unrestrict.

This oversight in commit 71ea0d6795 allows a malicious server to
inject shell commands into plain-text dump output that are run at
restore time on the machine running psql.  To fix, interpret all
text after \unrestrict until the end of the line as its argument.

Reported-by: Lucas Velgus <email>
Reported-by: Filip Janus <email>
Reported-by: Daniel Bakker <email>
Author: Nathan Bossart <email>
Reviewed-by: Robert Haas <email>
Reviewed-by: Noah Misch <email>
Security: CVE-2026-18408
Backpatch-through: 14
```

Sixteen lines, and they divide cleanly. The first line is a summary short
enough to read in a list, prefixed with the area it touches - `psql:` - which
is a convention rather than a rule. Then a blank line, then four lines of
prose saying what was wrong and what the fix is: a previous commit allowed a
malicious server to inject shell commands into plain-text dump output that are
run at restore time on the machine running psql, and the fix is to interpret
all text after `\unrestrict` until the end of the line as its argument.

Then eight lines that are not prose at all. Three `Reported-by` lines, an
`Author`, two `Reviewed-by`, a `Security` naming a CVE, and a
`Backpatch-through: 14`. The addresses are replaced with `<email>` here; in the
repository they are the people's own. Read the eight lines as a record and they
answer every question you would otherwise have to ask on a mailing list: three
people found it independently, one person wrote the fix, two reviewed it, it is
a security issue with a number you can look up, and it was applied to every
branch back to 14.

The diff is three files.

```console runnable
$ cd /home/learner/lab/hw/pg && git show --stat --format= 71ca694c73cd1a808a393b2d5076e0518404468e | sed "s/ *$//"
 doc/src/sgml/ref/psql-ref.sgml |  5 +++++
 src/bin/psql/command.c         | 10 ++++++++--
 src/bin/psql/t/001_basic.pl    |  7 +++++++
 3 files changed, 20 insertions(+), 2 deletions(-)
```

`doc/src/sgml/ref/psql-ref.sgml`, `src/bin/psql/command.c` and
`src/bin/psql/t/001_basic.pl`: the documentation, the code, and a test. Twenty
insertions and two deletions across the three. That shape is what the project
expects of a change, and it is the most useful single thing in this lesson. A
patch that changes behaviour and does not change the documentation is
incomplete. A patch that fixes a bug and does not add a test that would have
caught it is incomplete. This is a four-line security fix and it still has all
three parts.

```console runnable
$ cd /home/learner/lab/hw/pg && printf "trailer lines %s  of %s message lines\n" "$(git log -1 --format=%B 71ca694c73cd1a808a393b2d5076e0518404468e | grep -cE '^[A-Z][a-z-]+(-[a-z]+)*: ')" "$(git log -1 --format=%B 71ca694c73cd1a808a393b2d5076e0518404468e | grep -c '')"
trailer lines 8  of 16 message lines
```

Eight trailer lines of sixteen message lines. Half of this commit message is
machine-readable metadata, and that is normal here.

## The census, over two hundred commits

One commit proves nothing about a process. Two hundred is enough to measure.

```console runnable
$ cd /home/learner/lab/hw/pg && for TR in Author Reviewed-by Reported-by Discussion Backpatch-through Security Co-authored-by Tested-by; do printf "%-20s %s\n" "$TR" "$(git log -200 --format=%B | grep -c "^$TR:")"; done
Author               149
Reviewed-by          193
Reported-by          123
Discussion           167
Backpatch-through    178
Security             38
Co-authored-by       10
Tested-by            6
```

Of two hundred commits: a hundred and forty nine name an `Author`, a hundred
and ninety three name at least one `Reviewed-by`, a hundred and twenty three
name a `Reported-by`, a hundred and sixty seven link a `Discussion`, a hundred
and seventy eight say how far they were back-patched, thirty eight carry a
`Security` line, ten have a `Co-authored-by` and six a `Tested-by`.

The first two numbers are the ones to sit with. A hundred and forty nine of
two hundred name an author, which means the other fifty one were written by
the committer. And a hundred and ninety three of two hundred name a reviewer,
which means the review is not a formality that happens to patches from
outside: almost everything that goes into this tree was read by somebody other
than the person who wrote it, including the committers' own work.

```console runnable
$ cd /home/learner/lab/hw/pg && git log -200 --format="%cn" | iconv -f UTF-8 -t ASCII//TRANSLIT | sort | uniq -c | sort -rn | sed -n "1,10p"
     36 Noah Misch
     31 Tom Lane
     22 Michael Paquier
     18 Fujii Masao
     10 Heikki Linnakangas
      8 Alvaro Herrera
      7 Richard Guo
      7 Melanie Plageman
      6 Nathan Bossart
      6 Jeff Davis
```

The twelve most frequent committers over two hundred commits, and the
distribution is steep: thirty six, thirty one, twenty two and eighteen for the
top four, then a long tail. Note that `Alvaro Herrera` appears without the
accent on the first A, because every name in this lesson has been
transliterated to ASCII; the repository has it correctly.

```console runnable
$ cd /home/learner/lab/hw/pg && printf "distinct committers %s  distinct names in Author trailers %s  distinct reviewers %s\n" "$(git log -200 --format=%cn | sort -u | grep -c '')" "$(git log -200 --format=%B | grep '^Author:' | sed 's/^Author: //' | sort -u | grep -c '')" "$(git log -200 --format=%B | grep '^Reviewed-by:' | sed 's/^Reviewed-by: //' | sort -u | grep -c '')"
distinct committers 26  distinct names in Author trailers 77  distinct reviewers 70
```

Twenty six distinct committers against seventy seven distinct names in
`Author` trailers and seventy distinct reviewers. Those three numbers are the
project's shape in one line. A small group has commit access; three times as
many people write the patches; and about as many people review as write. If
you wanted one statistic for "is this project a committee or a crowd", it is
seventy against twenty six.

Where the discussion happened is also recorded.

```console runnable
$ cd /home/learner/lab/hw/pg && git log -200 --format=%B | grep "^Discussion:" | sed "s|.*https*://||; s|/.*||" | sort | uniq -c
      1 github.com
    152 postgr.es
      1 postgre.es
     13 www.postgresql.org
```

A hundred and fifty two of the links are to `postgr.es`, thirteen to
`www.postgresql.org`, one to `github.com` - and one to `postgre.es`, which
does not exist. That last one is a typo in a real commit message, and it is
left in this output rather than filtered out, because it is a useful reminder
about what a trailer is. A `Discussion:` line is text in a commit message. It
is conventional, it is machine-read by tooling, and nothing validates it.

```console runnable
$ cd /home/learner/lab/hw/pg && git log -200 --format=%B | grep "^Discussion:" | sed -n "1,3p" | sed "s/^Discussion: *//"
https://www.postgresql.org/message-id/OS9PR01MB1317436E07D06281AD1A0452F94DD2%40OS9PR01MB13174.jpnprd01.prod.outlook.com
https://postgr.es/m/19457-4bab15c17aea36c7@postgresql.org
https://postgr.es/m/CADkLM=c3JivzHNXLt-X_JicYknRYwLTiOCHOPiKagm2_vdrFUg@mail.gmail.com
```

Three of them in full. The first is a `message-id` URL on the project's own
website, with the message id in it percent-encoded. The second and third are
`postgr.es/m/<message-id>`, which is the project's short redirector to the
same archive. A message id is globally unique and is assigned by whichever
mail client sent the message, which is why two of these three carry Outlook
and Gmail domains: the id outlives the mail server, so the link keeps working.

The last question the census can answer is whether the three-part shape of
that one commit holds generally.

```console runnable
$ cd /home/learner/lab/hw/pg && git log -200 --format="C %h" --name-only | awk '/^C /{if (t) nt++; if (d) nd++; t=0; d=0; n++; next} /^src\/test\/|\/t\/[^\/]*\.pl$|\/expected\/|\/sql\//{t=1} /^doc\//{d=1} END{if (t) nt++; if (d) nd++; printf "commits %d  touching a test %d  touching the docs %d\n", n, nt, nd}'
commits 200  touching a test 83  touching the docs 28
```

Eighty three of two hundred commits touch a test, twenty eight touch the
documentation. Those are lower than the one commit above might have led you to
expect, and the reason is that most commits do not change behaviour: a
refactor, a comment fix, a compiler warning, a back-patched follow-up to
something already tested. The rule is not "every commit has a test". It is
that a commit which changes what the server does has one, and when you are the
one submitting the patch you are not in a position to argue about which kind
yours is.

## The loop back to the release notes

The previous lesson read the release notes and found that each entry carries,
in a comment nobody renders, the hash of every branch the change was applied
to. This commit is one of those hashes.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6/doc/src/sgml && grep -n "71ca694c7" release-18.sgml | expand -t 4 | cut -c1-96
791:Branch: REL_18_STABLE [71ca694c7] 2026-08-10 06:38:13 -0700
801:      <ulink url="&commit_baseurl;71ca694c7">&sect;</ulink>
```

Two lines in `release-18.sgml`: line 791 is a `Branch:` line inside the
comment, naming `REL_18_STABLE` and the abbreviated hash and the timestamp it
landed, and line 801 is the rendered link - a `ulink` whose URL is the commit
base entity plus the same short hash, and whose visible text is a section
sign.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6/doc/src/sgml && sed -n "786,818p" release-18.sgml | sed -E "s/<[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+>/<email>/g"
    <listitem>
<!--
Author: Nathan Bossart <email>
Branch: master [086f6f176] 2026-08-10 06:37:50 -0700
Branch: REL_19_STABLE [0119aa30e] 2026-08-10 06:38:06 -0700
Branch: REL_18_STABLE [71ca694c7] 2026-08-10 06:38:13 -0700
Branch: REL_17_STABLE [0bfac9e1f] 2026-08-10 06:38:19 -0700
Branch: REL_16_STABLE [33d0c63fb] 2026-08-10 06:38:25 -0700
Branch: REL_15_STABLE [df245c374] 2026-08-10 06:38:31 -0700
Branch: REL_14_STABLE [2006fca40] 2026-08-10 06:38:37 -0700
-->
     <para>
      Do not do backquote expansion on the argument
      of <application>psql</application>'s <command>\unrestrict</command>
      command (Nathan Bossart)
      <ulink url="&commit_baseurl;71ca694c7">&sect;</ulink>
     </para>

     <para>
      This oversight in the fix for CVE-2025-8714 allows a malicious
      server to inject shell commands into plain-text dump output that
      will be run at restore time on the machine
      running <application>psql</application>, the exact scenario that
      CVE-2025-8714 intended to prevent.
     </para>

     <para>
      The <productname>PostgreSQL</productname> Project thanks
      Lucas Velgus, Filip Janus, and Daniel Bakker
      for reporting this problem.
      (CVE-2026-18408)
     </para>
    </listitem>
```

The whole entry. The comment at the top names the author and seven branches
with a hash and a timestamp each, all within a minute of one another on one
morning, which is what a co-ordinated security back-patch looks like from the
outside. Then three paragraphs of rendered prose: what the change is, who
wrote it, a link; what the problem was, named against the earlier CVE it was a
fix for; and the project's thanks to the three people who reported it, with
this fix's own CVE number.

Compare that entry with the commit message you just read and the relationship
is exact. The commit's `Author` is the name in brackets. The commit's three
`Reported-by` lines are the three names in the acknowledgement. The commit's
`Security` line is the CVE at the end. The commit's prose is the second
paragraph, rewritten in the manual's voice. Nothing in the entry is new
information; it is the commit message, edited for a reader who is deciding
whether to upgrade.

That transformation is not done by hand, or not entirely.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && sed -n "11,34p" src/tools/add_commit_links.pl | expand -t 8
#
# This script adds commit links to the release notes.
#
# Usage: cd to top of source tree and issue
#       src/tools/add_commit_links.pl release_notes_file
#
# The script can add links for release note items that lack them, and update
# those that have them.  The script is sensitive to the release note file being
# in a specific format:
#
#  * File name contains the major version number preceded by a dash
#    and followed by a period
#  * Commit text is generated by src/tools/git_changelog
#  * SGML comments around commit text start in the first column
#  * The commit item title ends with an attribution that ends with
#    a closing parentheses
#  * previously added URL link text is unmodified
#  * a "<para>" follows the commit item title
#
# The major version number is used to select the commit hash for minor
# releases.  An error will be generated if valid commits are found but
# no proper location for the commit links is found.

use strict;
```

`add_commit_links.pl` adds the commit links to the release notes, and its
header is a list of the things it requires of the file it is editing: the file
name must contain the major version number preceded by a dash and followed by
a period, the commit text must have been generated by
`src/tools/git_changelog`, the SGML comments around that commit text must start
in the first column, the item title must end with an attribution ending in a
closing parenthesis, and a `<para>` must follow the title.

Read that list as what it is: the format of the release notes is not a style,
it is an interface between two scripts. The reason every entry looks the same
is that one program writes the comment and another program reads it.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && sed -n "1,30p" src/tools/git_changelog | grep -v "^$" | expand -t 8
#!/usr/bin/perl
# Copyright (c) 2021-2025, PostgreSQL Global Development Group
#
# src/tools/git_changelog
#
# Display all commits on active branches, merging together commits from
# different branches that occur close together in time and with identical
# log messages.
#
# By default, commits are annotated with branch and release info thus:
# Branch: REL8_3_STABLE Release: REL8_3_2 [92c3a8004] 2008-03-29 00:15:37 +0000
# This shows that the commit on REL8_3_STABLE was released in 8.3.2.
# Commits on master will usually instead have notes like
# Branch: master Release: REL8_4_BR [6fc9d4272] 2008-03-29 00:15:28 +0000
# showing that this commit is ancestral to release branches 8.4 and later.
# If no Release: marker appears, the commit hasn't yet made it into any
# release.
#
# The --brief option shortens that to a format like:
# YYYY-MM-DD [hash] abbreviated commit subject line
# Since the branch isn't shown, this is mainly useful in conjunction
# with --master-only.
#
# Most of the time, matchable commits occur in the same order on all branches,
# and we print them out in that order.  However, if commit A occurs before
# commit B on branch X and commit B occurs before commit A on branch Y, then
# there's no ordering which is consistent with both branches.  In such cases
# we sort a merged commit according to its timestamp on the newest branch
```

And here is the program that writes the comment. `git_changelog` displays all
commits on active branches, merging together commits from different branches
that occur close together in time and with identical log messages - which is
exactly how one logical change applied to seven branches becomes one entry
with seven `Branch:` lines. The header even documents the annotation format
the previous lesson had to work out by reading it, including the `Release:`
marker that says which release a commit first appeared in, and the note that
if no `Release:` marker appears the commit has not yet made it into any
release.

## The release checklist

All of that happens in an order, and the order is a text file.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && sed -n "1,16p" src/tools/RELEASE_CHANGES | expand -t 8
For All Releases (major, minor, beta, RC)
================

* Release version number changes
        o run src/tools/version_stamp.pl, then run autoconf
          (by packager) (beta)

* Release notes
        o run git log and, if useful, src/tools/git_changelog
        o update doc/src/sgml/release-NN.sgml in relevant branches
        o run spellchecker on result
        o add SGML markup
        o run src/tools/add_commit_links.pl

* Update timezone data to match latest IANA timezone database and new
  Windows releases, if any (see src/timezone/README)
```

The first sixteen lines, and they are the first two items for any release.
Release version number changes: run `src/tools/version_stamp.pl`, then run
`autoconf`, and the annotation `(by packager) (beta)` says who does it and
when. Release notes: run `git log` and, if useful,
`src/tools/git_changelog`; update `doc/src/sgml/release-NN.sgml` in the
relevant branches; run a spellchecker on the result; add SGML markup; run
`src/tools/add_commit_links.pl`.

Five steps, in order, naming two of the three scripts this lesson has read.
Everything the previous lesson found in the release notes - the generated
comments, the merged branch lines, the section-sign links - is the output of
step five of item two of this list.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && grep -n "^====*$" -B1 src/tools/RELEASE_CHANGES | grep -v "^--" | grep -v "====" | expand -t 4
1-For All Releases (major, minor, beta, RC)
30-For Major Releases
65-Pre-Beta Tasks
86-Starting a New Development Cycle
131-Creating Back-Branch Release Notes
158-Retiring a Branch
175-Major Version
198-Minor Version
220-Minimizing Changes
```

Nine sections. For all releases, for major releases, pre-beta tasks, starting
a new development cycle, creating back-branch release notes, retiring a
branch, and then three sections about version numbers and minimising changes.
That is the project's year, written as a checklist, in two hundred and fifty
nine lines of plain text with no markup at all, because the audience is one
person doing a job rather than a reader of the manual.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && sed -n "1,24p" src/tools/version_stamp.pl | grep -v "^$" | expand -t 8
#! /usr/bin/perl
#################################################################
# version_stamp.pl -- update version stamps throughout the source tree
#
# Copyright (c) 2008-2025, PostgreSQL Global Development Group
#
# src/tools/version_stamp.pl
#################################################################
#
# This script updates the version stamp in configure.ac, and also in assorted
# other files wherein it's not convenient to obtain the version number from
# configure's output.  Note that you still have to run autoconf afterward
# to regenerate configure from the updated configure.ac.
#
# Usage: cd to top of source tree and issue
#       src/tools/version_stamp.pl MINORVERSION
# where MINORVERSION can be a minor release number (0, 1, etc), or
# "devel", "alphaN", "betaN", "rcN".
#
use strict;
use warnings FATAL => 'all';
```

The first script on the checklist. `version_stamp.pl` updates the version
stamp in `configure.ac` and in assorted other files where it is not convenient
to obtain the version number from configure's output, and it warns you that
you still have to run `autoconf` afterwards. Its argument is a minor release
number, or one of `devel`, `alphaN`, `betaN`, `rcN`. The commit at the tip of
the clone in this lab - `Stamp 18.6.` - is this script's output, committed.

## How to report a problem

The chapter for everybody who is not submitting a patch is a different file,
and it is the one the project points at from its website.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6/doc/src/sgml && sed -n "30,50p" problems.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref +linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
Identifying Bugs
Before you report a bug, please read and re-read the documentation to
verify that you can really do whatever it is you are trying. If it is not
clear from the documentation whether you can do something or not, please
report that too; it is a bug in the documentation. If it turns out that a
program does something different from what the documentation says, that is
a bug. That might include, but is not limited to, the following
circumstances: A program terminates with a fatal signal or an operating
system error message that would point to a problem in the program. (A
counterexample might be a disk full message, since you have to fix that
yourself.)
```

Read the documentation and re-read it to verify you can really do whatever it
is you are trying - and then the sentence that is the most generous thing in
the whole manual: if it is not clear from the documentation whether you can do
something or not, please report that too, it is a bug in the documentation.

A project that treats its own unclear sentences as bugs in the same tracker as
its crashes is making a claim about what the documentation is for. The lesson
on the documentation found the same chapter from the other side; this is the
paragraph it was pointing at.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6/doc/src/sgml && sed -n "146,199p" problems.sgml | tr "\n" " " | tr -s " " | sed "s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g" | sed -E "s|<xref +linkend=\"([^\"]+)\"[^>]*>|[\1]|g" | sed "s/<[^>]*>//g" | sed "s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | sed "s/^ *//" | tr -s " " | grep -v "^$" | fold -s -w 76 | sed "s/ *$//"
If your application uses some other client interface, such as PHP, then
please try to isolate the offending queries. We will probably not set up a
web server to reproduce your problem. In any case remember to provide the
exact input files; do not guess that the problem happens for large files or
midsize databases, etc. since this information is too inexact to be of use.
The output you got. Please do not say that it didn't work or crashed. If
there is an error message, show it, even if you do not understand it. If
the program terminates with an operating system error, say which. If
nothing at all happens, say so. Even if the result of your test case is a
program crash or otherwise obvious it might not happen on our platform. The
easiest thing is to copy the output from the terminal, if possible.
If you are reporting an error message, please obtain the most verbose form
of the message. In psql, say \set VERBOSITY verbose beforehand. If you are
extracting the message from the server log, set the run-time parameter
[guc-log-error-verbosity] to verbose so that all details are logged.
In case of fatal errors, the error message reported by the client might not
contain all the information available. Please also look at the log output
of the database server. If you do not keep your server's log output, this
would be a good time to start doing so.
The output you expected is very important to state. If you just write This
command gives me that output. or This is not what I expected., we might run
it ourselves, scan the output, and think it looks OK and is exactly what we
expected. We should not have to spend the time to decode the exact
semantics behind your commands. Especially refrain from merely saying that
This is not what SQL says/Oracle does. Digging out the correct behavior
from SQL is not a fun undertaking, nor do we all know how all the other
relational databases out there behave. (If your problem is a program crash,
you can obviously omit this item.)
```

The rest of the chapter is the most practical writing in the manual, and it is
all about one thing: making your report reproducible by somebody who does not
have your machine. Provide the exact input files; do not guess that the problem
happens for large files. Show the output you got, and please do not say that it
did not work or crashed - if there is an error message, show it, even if you do
not understand it. Get the most verbose form of the message: `\set VERBOSITY
verbose` in psql, or `log_error_verbosity` set to verbose on the server. Look
at the server log as well as the client, because in case of fatal errors the
client's message might not contain all the information available. And state the
output you expected, because otherwise the developers might run your case, look
at the output, and think it looks fine.

The paragraph about the expected output is worth reading twice if you have ever
filed a bug anywhere. It asks you not to write "this is not what SQL says" or
"this is not what Oracle does", for a stated reason: digging the correct
behaviour out of the standard is not a fun undertaking, and nor do we all know
how all the other relational databases out there behave.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6/doc/src/sgml && grep -n "pgsql-bugs\|pgsql-hackers\|pgsql-docs\|bugform" problems.sgml | expand -t 4 | cut -c1-96
299:   <email>pgsql-bugs@lists.postgresql.org</email>.
309:   <email>pgsql-bugs@lists.postgresql.org</email> mailing list.
315:   <literal>pgsql-bugs</literal>.  Security issues can be
330:   the developers' mailing list <email>pgsql-hackers@lists.postgresql.org</email>.
334:   discussion about your bug report on <literal>pgsql-hackers</literal>,
340:   is the documentation mailing list <email>pgsql-docs@lists.postgresql.org</email>.
347:   send mail to <email>pgsql-hackers@lists.postgresql.org</email>,
```

Three mailing lists and their jobs: `pgsql-bugs` for bug reports, with the note
that security issues go elsewhere; `pgsql-hackers` for development discussion,
and for your report if there is already discussion happening about it; and
`pgsql-docs` for documentation. These are the addresses in the manual's own
source, so they are the ones shipped with the release you are running rather
than whatever a search engine turns up.

## The licence, and the other two engines

One file decides what all of the above is worth to you, and it is shorter than
any other file in this lesson.

```console runnable
$ ls /usr/share/doc/mysql-server /usr/share/doc/sqlite3 && printf "postgres copyright %s  mysql %s  sqlite %s\n" "$(grep -c '' /usr/share/doc/postgresql-18/copyright)" "$(grep -c '' /usr/share/doc/mysql-server/copyright)" "$(grep -c '' /usr/share/doc/sqlite3/copyright)"
/usr/share/doc/mysql-server:
README.Debian.gz
changelog.Debian.gz
copyright
examples
mysqld.sym.gz

/usr/share/doc/sqlite3:
changelog.Debian.gz
copyright
postgres copyright 270  mysql 598  sqlite 49
```

Three packages' copyright files on this node, at two hundred and seventy, five
hundred and ninety eight and forty nine lines. Those are the packager's files,
which enumerate the licence of every component. The project's own is in the
tree.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && sed -n "1,12p" COPYRIGHT && printf "licence lines %s\n" "$(grep -c '' COPYRIGHT)"
PostgreSQL Database Management System
(also known as Postgres, formerly known as Postgres95)

Portions Copyright (c) 1996-2026, PostgreSQL Global Development Group

Portions Copyright (c) 1994, The Regents of the University of California

Permission to use, copy, modify, and distribute this software and its
documentation for any purpose, without fee, and without a written agreement
is hereby granted, provided that the above copyright notice and this
paragraph and the following two paragraphs appear in all copies.

licence lines 23
```

Twenty three lines. Two copyright holders - the PostgreSQL Global Development
Group for 1996 to 2026, and the Regents of the University of California for
1994, which is Postgres95's ancestry still in the header - and then permission
to use, copy, modify and distribute the software and its documentation for any
purpose, without fee and without a written agreement, provided the notice
appears in all copies.

That is the whole licence. There is no copyleft clause, no patent grant, no
contributor agreement to sign, and nothing that distinguishes commercial use
from any other. Twenty three lines is unusual and it is deliberate: this
licence is why the engine is embedded in a dozen commercial products under
other names.

The packagers' files tell a different story about the same software.

```console runnable
$ for F in postgresql-18 mysql-server sqlite3; do printf "%s  %s distinct licences\n" "$F" "$(grep -h "^License:" /usr/share/doc/$F/copyright | sort -u | grep -c '')"; grep -h "^License:" /usr/share/doc/$F/copyright | sed "s/^License: //" | sort -u | sed "s/^/  /"; done
postgresql-18  11 distinct licences
  BSD-2-clause
  BSD-3-Clause
  BSD-3-clause
  Custom-Unicode
  Custom-pg_dump
  Custom-regex
  PostgreSQL
  PostgreSQL and Custom-regex and Tcl
  Tcl
  double-metaphone
  nagaysau-ishii
mysql-server  10 distinct licences
  BSD-2-clause
  BSD-3-clause
  BSD-3-clause and GPL-2
  Boost-1.0
  GPL-2
  GPL-2+
  ISC
  LGPL
  public-domain
  zlib/libpng
sqlite3  2 distinct licences
  GPL-2+
  public-domain
```

Eleven distinct licence names in the PostgreSQL package. One of them is
`PostgreSQL`, which is the twenty three lines above; the rest are the licences
of code the project vendored - a regex engine from Tcl, the Unicode tables, a
double-metaphone implementation, the Japanese character conversion tables whose
licence is named after its two authors - and one entry that is three licences
joined by `and` for a file that is under all of them. Note also `BSD-3-Clause`
and `BSD-3-clause` listed as two names differing only in case, which is the
packager's file being hand-maintained.

MySQL's package names ten, and the one that matters is `GPL-2`: the server
itself is copyleft, which is a different bargain from the one above, and is why
that engine has a commercial licence sold separately. SQLite names two, and the
interesting one is `public-domain`, which is that project's famous position -
the library is dedicated to the public domain and not licensed at all - with
the `GPL-2+` applying to the Debian packaging around it.

So three engines, three answers: give it away with a notice, give it away with
a condition, or give it away with nothing at all.

One last script, because it is the licence as a process rather than a file.

```console runnable
$ cd /home/learner/lab/hw/postgresql-18.6 && sed -n "1,22p" src/tools/copyright.pl | grep -v "^$" | expand -t 8
#!/usr/bin/perl
#################################################################
# copyright.pl -- update copyright notices throughout the source tree, idempotently.
#
# Copyright (c) 2011-2025, PostgreSQL Global Development Group
#
# src/tools/copyright.pl
#
# FYI, Tie adds a trailing newline on the last line if missing.
#################################################################
use strict;
use warnings FATAL => 'all';
use File::Find;
use File::Basename;
use Tie::File;
my $pgdg = 'PostgreSQL Global Development Group';
my $cc = 'Copyright \(c\)';
my $ccliteral = 'Copyright (c)';
```

`copyright.pl` updates the copyright notices throughout the source tree,
idempotently. It is run once a year, it finds every `Copyright (c)` line in the
tree, and it extends the year range. The word `idempotently` in the first line
is the useful part: the script can be run twice and the second run changes
nothing, which is the only way a script that edits every file in a tree is safe
to put on a checklist.

## Clearing up

```console runnable
$ rm -rf /home/learner/lab/hw && ls /home/learner/lab && printf "course cluster processes %s\n" "$(pgrep -x postgres | grep -c '')"
hw-src
rn-src
course cluster processes 9
```

The tree, the clone and the scratch directory are gone. The two source caches
are left for a later lesson, and the course cluster's nine processes were never
touched, because nothing in this lesson started a server.

```quiz
id: q-hw-pgindent-zero
question: A hundred and eighty nine C files from four subsystems were copied out of the tarball, run through `pgindent`, and compared with the originals. Nought differed. What does that establish?
options:
  - text: The tree is already in the exact form the indenter produces, so a formatting difference in a patch is mechanically detectable
    correct: true
    explain: The indenter is idempotent over the whole tree, which is what makes the formatting rules enforceable rather than aspirational. A reviewer never has to mention whitespace, because `pgindent --check` answers in one command and exits 2 when a file is not in project form. That is also why the README can say formatting is not required of a submitted patch - the indenter is run before the next release, so it will be fixed either way.
  - text: Those four subsystems are listed in `exclude_file_patterns`, so the indenter skipped them
    why: The exclude file names assembly-bearing headers under `src/include/storage` and `src/include/port/atomics`, and C++-bearing ones under `src/include/jit`. None of the four directories measured is excluded, and an excluded file would have been skipped rather than compared as identical.
  - text: The comparison passed because `perltidy` is missing, so the run did nothing
    why: The missing `perltidy` stops the Perl half only. The C half uses `pg_bsd_indent`, which is installed, and the preceding blocks show it rewriting a badly formatted file in place.
  - text: The indenter reformats only the files named on the command line by `--commit`, so copies are left alone
    why: The `--commit=gitref` option is one way of choosing files. Naming a file directly is another, and the blocks show a named copy being rewritten.
```

```quiz
id: q-hw-ci-os-only
question: A developer pushes a branch to their GitHub fork and the CI builds on nine platforms, which is slower than they want while chasing one Linux failure. What does the project's own configuration offer?
options:
  - text: A line reading `ci-os-only` followed by the platform names in the commit message, which the Starlark script reads and turns into the enable variables
    correct: true
    explain: The `compute_environment_vars()` function reads `CIRRUS_CHANGE_MESSAGE`, matches a line beginning with that tag, splits the rest on commas and spaces, and sets `CI_LINUX_ENABLED` and its eight siblings accordingly. With no such line every platform is enabled. The comment gives the reason - it shortens the push-wait-for-ci cycle when debugging operating system specific failures - and `sanitycheck` is in the list of nine so that it can be turned off the same way.
  - text: An `only_if` edit in `.cirrus.tasks.yml`, committed on the branch
    why: That would work but it is a change to a tracked file that has to be reverted before the patch is submitted. The tag exists so the choice lives in a commit message instead.
  - text: A repository-level variable, since the computed variables are the only mechanism and they come from Cirrus settings
    why: Two repository variables exist - `REPO_CI_CONFIG_GIT_URL` for a different machine configuration and `REPO_CI_AUTOMATIC_TRIGGER_TASKS` for the three manual tasks - but neither selects platforms. The commit message does.
  - text: Nothing, because the nine tasks are unconditional and the gating is done by the buildfarm
    why: Six tasks carry an `only_if` on a `CI_*_ENABLED` variable and SanityCheck carries a `skip` on one. The buildfarm tests merged branches in the main repository and has no part in a personal fork's CI.
```

```quiz
id: q-hw-skip-not-only-if
question: Seven of the eight task blocks in `.cirrus.tasks.yml` are gated by `only_if`. SanityCheck uses `skip` instead. Why?
options:
  - text: Because cirrus warns about an `only_if` condition that does not match, and `skip` makes the task exist and do nothing
    correct: true
    explain: The comment above the line says exactly that. `only_if` decides whether a task exists at all, so a non-matching condition produces a warning; `skip` keeps the task in the graph and skips its work. The behaviour wanted is identical, and the keyword was chosen to keep the log clean.
  - text: Because SanityCheck has to run on every push, and `skip` is advisory where `only_if` is binding
    why: Both are binding. The `skip` line reads `$CI_SANITYCHECK_ENABLED == false`, so a commit tagged for one other OS does not run the sanity check at all.
  - text: Because the other seven tasks depend on it, and a task named in `depends_on` cannot carry an `only_if`
    why: Seven tasks do name it in `depends_on`, but that is not the reason given. The comment names the warning.
  - text: Because `skip` is the older spelling and that task block has not been updated
    why: Nothing in the file suggests that, and the four-line comment explaining the choice was written deliberately.
```

```quiz
id: q-hw-author-vs-committer
question: The teaching commit records Nathan Bossart as the author and Noah Misch as the committer, and the census finds twenty six distinct committers against seventy seven distinct names in `Author` trailers. What is the relationship?
options:
  - text: A patch is written by a contributor and applied by one of a much smaller group who hold commit access
    correct: true
    explain: Git stores the author and the committer separately, and this project uses the distinction as its permissions model. Twenty six people committed the two hundred commits; seventy seven are named as authors; seventy more are named as reviewers. The author field is also absent on fifty one of the two hundred, which are the commits a committer wrote themselves.
  - text: The author wrote the patch and the committer reviewed it, so the committer is always one of the `Reviewed-by` names
    why: Noah Misch does appear in this commit's `Reviewed-by` lines, but that is not a rule. A committer can apply a patch they did not review, and the review trailers are recorded separately for that reason.
  - text: The two fields differ only when a patch is back-patched, since the back-patch is applied by somebody else
    why: The `Backpatch-through` trailer is an independent one. The author and committer differ on any commit whose patch came from outside the committer, back-patched or not.
  - text: Seventy seven is the number of people with commit access and twenty six is the number active in this window
    why: The counts are the other way round. Twenty six is the number of distinct committers of these two hundred commits, and seventy seven is the number of distinct names in `Author` trailers.
```

```quiz
id: q-hw-three-part-patch
question: The teaching commit's diff touches `doc/src/sgml/ref/psql-ref.sgml`, `src/bin/psql/command.c` and `src/bin/psql/t/001_basic.pl`. Why is that shape worth copying?
options:
  - text: Because a change to behaviour needs the documentation and a test alongside the code, and this is a four-line security fix that still has all three
    correct: true
    explain: Twenty insertions and two deletions across three files, one of each kind. The documentation is how a user learns the new behaviour, the test is what stops the bug coming back, and both are expected of a patch that changes what the server does. The census puts the general rate at eighty three of two hundred commits touching a test and twenty eight touching the documentation, because most commits are refactors and warning fixes that change nothing a user can see.
  - text: Because every commit in the repository touches exactly those three kinds of file
    why: The census says otherwise. Eighty three of two hundred touch a test and twenty eight touch the documentation, so most commits do not have all three parts.
  - text: Because a security fix is required to carry a TAP test, which is why the third file is a `.pl`
    why: The TAP test is there because the fix is to psql's argument parsing, which is testable from outside with a script. There is no rule tying security fixes to one test suite.
  - text: Because the release notes are generated from the diff, so a change with no documentation edit gets no entry
    why: The release notes are generated from commit messages by `git_changelog`, then linked by `add_commit_links.pl`. The diff's file list has nothing to do with whether an entry appears.
```

```quiz
id: q-hw-release-notes-interface
question: The header of `add_commit_links.pl` lists five things it requires of the release notes file, including that the commit text was generated by `git_changelog` and that the SGML comments around it start in the first column. What does that list tell you?
options:
  - text: That the release notes format is an interface between two programs rather than a house style
    correct: true
    explain: One script writes the comment block and the other reads it to place the links, so the column position of a comment marker and the closing parenthesis of an attribution are load-bearing. That is why every entry in `release-18.sgml` has the same shape, and why the previous lesson could count seven hundred and sixty section-sign links and two thousand branch lines with a grep.
  - text: That the file is generated from the repository on every documentation build
    why: It is a tracked source file, edited by hand between the two scripts' runs. The documentation build generates seven other files, and the release notes are not among them.
  - text: That a hand-written entry is rejected by the documentation build
    why: The build validates XML, not entry shape. A hand-written entry renders; what it loses is the automatic commit link.
  - text: That the comments are rendered into the manual, which is why their column matters
    why: The comments are never rendered. That is what makes them a convenient place for machine-readable data, and the script reads them from the source file.
```

```quiz
id: q-hw-ereport-shape
question: In `int4div`, the error is raised as `ereport(ERROR, (errcode(...), errmsg(...)))`. Why is the message text passed as a function call inside the macro rather than as an argument to it?
options:
  - text: Because `ereport` takes only the severity, and every optional element arrives by calling an auxiliary function inside the call
    correct: true
    explain: The manual's own words are that `ereport` is just a shell macro that exists mainly for the syntactic convenience of making message generation look like a single function call. The design lets a message carry any subset of a long list of optional parts - detail, hint, SQLSTATE, position, context - without a fixed argument list, and the parts are named rather than positional.
  - text: Because `errmsg` has to run before `ereport` so the message exists when the error is raised
    why: Evaluation order is not the reason. The auxiliary calls build up the message in the error data structure the macro set up, and the style guide treats the parts as named fields.
  - text: Because the SQLSTATE is generated at build time and can only be reached through a function
    why: The name `ERRCODE_DIVISION_BY_ZERO` is a generated macro, but it is passed as a plain argument to `errcode`. The generation has nothing to do with the macro's shape.
  - text: Because `elog` takes positional arguments and `ereport` is its wrapper, so the inner calls are compatibility shims
    why: The manual describes `elog` as the older cousin and is a separate, simpler interface. The auxiliary functions are how `ereport` accepts optional elements, not a shim for `elog`.
```

```quiz
id: q-hw-perltidy-pinned
question: The pgindent README asks for `perltidy` version 20230309 specifically, and says older and newer versions make different formatting choices. What problem does pinning the version solve?
options:
  - text: Two people running different versions would reformat each other's files on every commit, so the tool's version has to be part of the convention
    correct: true
    explain: A formatter that is not pinned turns every Perl file either person touches into a diff against the other person's taste, and the next commit reverses it. The README gives three ways to install the exact version, including the CPAN distribution file name, so there is no ambiguity about which one is meant. The same reasoning is why `pg_bsd_indent` is a fork shipped inside the tree rather than whatever indenter a platform happens to package.
  - text: Newer versions of `perltidy` reject the options in `perltidyrc`, so the pin is a compatibility floor
    why: The reason given is different formatting choices, not rejected options. A compatibility floor would read as a minimum version, and this is an exact version.
  - text: The pin exists because `perlcritic` requires it, and the two tools are installed together
    why: The `perlcritic` tool is a separate one with its own configuration under `src/tools/perlcheck`. Neither requires a particular version of the other.
  - text: It only matters for the build farm, since contributors are not expected to run the Perl formatter
    why: The README says `pgindent` should be run for every commit, and it indents both the C and the Perl code. The pin is for whoever runs it.
```

```quiz
id: q-hw-doc-bug
question: The chapter `problems.sgml` says that if it is not clear from the documentation whether you can do something, you should report that too, because it is a bug in the documentation. What does that policy imply in practice?
options:
  - text: An unclear sentence is reported on the same lists as a crash, and the documentation source sits in the same tree under the same review
    correct: true
    explain: The chapter names `pgsql-docs` for documentation problems and `pgsql-bugs` for bug reports, and the manual's source is three hundred and eighty nine files in `doc/src/sgml` versioned with the code. The teaching commit is the policy working - a four-line code fix whose diff includes `psql-ref.sgml` - and the census finds twenty eight of two hundred commits touching the documentation.
  - text: Documentation problems are tracked separately from code, which is why they have their own mailing list
    why: The separate list routes the mail; it does not separate the tracking. The fix lands as a commit in the same repository, often in the same commit as the code.
  - text: Only the project's own writers may change the manual, so a report is the only route available
    why: Nothing restricts who may submit a documentation patch, and the chapter invites reports precisely so that the text can be fixed.
  - text: The policy applies to the website rather than the shipped manual, since that is where most people read it
    why: The sentence is in the manual's own source in the tarball. The website is a rendering of those files.
```

## What to remember

The process is in the tree. Eleven files and three and a half thousand lines
hold the whole of it - `doc/src/sgml/sources.sgml` for coding conventions and
the error message style guide, `doc/src/sgml/problems.sgml` for how to report a
problem, `src/tools/pgindent/README` for formatting, `src/tools/ci/README` for
the CI, and `src/tools/RELEASE_CHANGES` for the release checklist. None of it
is on a website only, and all of it is versioned with the code it governs.

Formatting is a program, not a convention. Four-column tabs preserved, BSD
braces, eighty columns where reasonable, no `//` comments. `pgindent --diff`
shows what would change, `pgindent --check` exits 2 when something would, and
a hundred and eighty nine C files from four subsystems reindent to byte-for-byte
what is already in the tree. The project's advice is to make the new code look
like the existing code around it, because the indenter will fix the rest.

The error message style guide is four hundred and sixty three lines and twenty
five subsections, and it is worth reading once as a user of logs rather than as
a writer of code. A primary message is short and factual and fits on one line;
detail carries the implementation facts; a hint says what to do. Active voice,
no `I` for the program. And the tense is semantic - `could not open file` means
an attempt failed and may succeed next time, `cannot open file` means it never
will.

Your patch is expected in three parts. The teaching commit is a four-line
security fix and its diff still touches the documentation, the code and a
test. Across two hundred commits, eighty three touch a test and twenty eight
touch the documentation, because most commits change nothing a user can see -
but a commit that changes behaviour has both.

The commit message is half metadata. Eight trailer lines of sixteen on the
teaching commit, and over two hundred commits: a hundred and ninety three name
a reviewer, a hundred and sixty seven link the discussion, a hundred and
seventy eight say how far the fix was back-patched. Twenty six people committed
those two hundred commits; seventy seven are named as authors and seventy as
reviewers.

CI comes in two forms and you can steer one of them. The buildfarm tests
merged branches in the main repository; cirrus-ci tests unmerged work on a
GitHub fork, from `.cirrus.yml`, `.cirrus.star` and `.cirrus.tasks.yml`. Eight
tasks cover nine platform configurations, seven of them depend on a cheap
SanityCheck, and a line reading `ci-os-only` followed by platform names in your
commit message turns the rest off while you chase one failure.

The release notes are an interface between two scripts. `git_changelog`
merges one logical change's commits across branches into one entry with its
`Branch:` lines; `add_commit_links.pl` reads those comments and places the
section-sign links; `version_stamp.pl` writes the version number. All three are
named in `RELEASE_CHANGES`, in order, and the tip commit of a release - `Stamp
18.6.` here - is the last of them.

Reporting a problem well is documented, and the documentation counts as part of
the product. An unclear sentence is a bug. Show the exact input and the exact
output, get the verbose form of the message, read the server log as well as the
client, and state what you expected. `pgsql-bugs` for bugs, `pgsql-hackers` for
development, `pgsql-docs` for the manual.

The licence is twenty three lines with no copyleft clause and no contributor
agreement, which is why this engine turns up inside commercial products under
other names. The packager's file names eleven licences because of the code the
project vendored; MySQL's names `GPL-2` for the server itself, and SQLite's
names `public-domain`.

## Practical tasks

```task
id: p-hw-the-conventions-in-the-tree
title: "The conventions in the tree"
folder: /home/learner/lab/hw-t1
timeout: 300
setup: |
  set -e
  S=/home/learner/lab/hw-src
  W=/home/learner/lab/hw-t1
  mkdir -p $S
  if [ ! -s $S/postgresql-18.6.tar.gz ]; then
    cd $S && curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz
  fi
  rm -rf $W; mkdir -p $W; cd $W
  tar xf $S/postgresql-18.6.tar.gz
goal: |
  A source tree straight out of the tarball is unpacked in this folder, at
  `postgresql-18.6`. Everything the project requires of code and of error messages is
  written down inside it, and this task is that material read out of the tree. The course
  cluster is running beside you and nothing here needs it.
  
  Write four files in this folder.
  
  In `files.txt`: the line counts of the thirteen files that hold the project's process -
  the three documentation chapters, the release checklist, the two tool READMEs, the three
  CI files and the four scripts under `src/tools`; then how many entries `src/tools` holds
  and their names folded to a readable width; then the four `sect1` elements of
  `sources.sgml` with the line each starts on, and the line and subsection counts of the
  error message style guide.
  
  In `format.txt`: the first section of `sources.sgml` with its markup stripped and folded -
  the whitespace, brace and line length rules - then the section that follows it, which is
  the two comment forms and the project's own statement of whose job formatting is; then the
  contents of `src/tools/editors`, which is what that section points at.
  
  In `style.txt`: the twenty five subsection titles of the error message style guide with
  the line each starts on; then four of its sections with their markup stripped and folded -
  what goes where, voice and tense, the tricky words to avoid, and may against can against
  might.
  
  In `errors.txt`: the section of `sources.sgml` that explains `ereport` with its markup
  stripped and folded; then the `ereport` in `src/backend/utils/adt/int.c` with its line
  numbers, which is the one the lesson on building for development got a backtrace out of;
  then where its error code comes from - the line count of `src/backend/utils/errcodes.txt`
  and the entry that defines it - and how many `ereport` and `elog` calls the backend holds.
hints:
  - 'The thirteen files are the ones named in the lesson. `wc -l` takes them all in one invocation and `expand -t 8` keeps its columns aligned without tabs.'
  - 'The four `sect1` elements come out of `grep -n "<sect1 id=" sources.sgml`. The style guide is the third of them, and its line and subsection counts are a `sed -n` range piped to `grep -c` twice.'
  - 'For prose, the pipeline from the release notes lesson works unchanged here. Turn newlines into spaces, squeeze them, break on the closing paragraph and title tags, turn a cross-reference into its target in brackets, strip the rest of the markup, map the entities, then fold.'
  - 'The ranges to read are 8 to 32 and 33 to 86 for the formatting section, 91 to 120 for `ereport`, and 451 to 490, 613 to 668, 766 to 807 and 820 to 851 inside the style guide.'
  - 'The subsection titles are `grep -n "<title>"` over the style guide range, with the markup stripped. The line numbers are relative to the range, which is fine as long as you say so.'
  - 'For the `ereport` in context, `grep -n ""` numbers every line of the file and `sed -n` then takes the range you want, so the numbers are the file''s own. Lines 861 to 875 are the whole function head.'
solution: |
  cd /home/learner/lab/hw-t1
  W=/home/learner/lab/hw-t1
  T=$W/postgresql-18.6
  D=$T/doc/src/sgml
  PB='s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g'
  XR='s|<xref +linkend="([^"]+)"[^>]*>|[\1]|g'
  ST='s/<[^>]*>//g'
  EN='s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g'
  TR='s/ *$//'
  
  echo "=== the process in the tree" > $W/files.txt
  cd $T
  wc -l doc/src/sgml/sources.sgml doc/src/sgml/problems.sgml doc/src/sgml/docguide.sgml src/tools/RELEASE_CHANGES src/tools/pgindent/README src/tools/ci/README .cirrus.yml .cirrus.star .cirrus.tasks.yml src/tools/git_changelog src/tools/add_commit_links.pl src/tools/version_stamp.pl src/tools/copyright.pl | expand -t 8 >> $W/files.txt
  echo "--- the project tooling" >> $W/files.txt
  printf "entries under src/tools %s\n" "$(ls src/tools | grep -c '')" >> $W/files.txt
  ls src/tools | paste -sd" " - | fold -s -w 74 | sed "$TR" >> $W/files.txt
  echo "--- the coding conventions chapter" >> $W/files.txt
  grep -n "<sect1 id=" doc/src/sgml/sources.sgml | expand -t 4 >> $W/files.txt
  printf "style guide lines %s  subsections %s\n" "$(sed -n '440,902p' doc/src/sgml/sources.sgml | grep -c '')" "$(sed -n '440,902p' doc/src/sgml/sources.sgml | grep -c '<title>')" >> $W/files.txt
  
  cd $D
  echo "=== how the code is written" > $W/format.txt
  sed -n "8,32p" sources.sgml | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/format.txt
  echo "--- comments, and whose job formatting is" >> $W/format.txt
  sed -n "33,86p" sources.sgml | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/format.txt
  echo "--- the editor settings the chapter points at" >> $W/format.txt
  ls $T/src/tools/editors | paste -sd" " - >> $W/format.txt
  
  echo "=== the error message style guide" > $W/style.txt
  sed -n "440,902p" sources.sgml | grep -n "<title>" | sed "s/<[^>]*>//g" | sed "$TR" | expand -t 4 >> $W/style.txt
  echo "--- what goes where" >> $W/style.txt
  sed -n "451,490p" sources.sgml | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/style.txt
  echo "--- voice and tense" >> $W/style.txt
  sed -n "613,668p" sources.sgml | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/style.txt
  echo "--- tricky words, and may against can against might" >> $W/style.txt
  sed -n "766,807p" sources.sgml | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/style.txt
  sed -n "820,851p" sources.sgml | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/style.txt
  
  echo "=== how an error is raised" > $W/errors.txt
  sed -n "91,120p" sources.sgml | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/errors.txt
  echo "--- one ereport in the source" >> $W/errors.txt
  grep -n "" $T/src/backend/utils/adt/int.c | sed -n "861,875p" | expand -t 4 | sed "$TR" >> $W/errors.txt
  echo "--- where the error code comes from" >> $W/errors.txt
  printf "errcodes.txt lines %s  division by zero entries %s\n" "$(grep -c '' $T/src/backend/utils/errcodes.txt)" "$(grep -c 'ERRCODE_DIVISION_BY_ZERO' $T/src/backend/utils/errcodes.txt)" >> $W/errors.txt
  grep -n "ERRCODE_DIVISION_BY_ZERO" $T/src/backend/utils/errcodes.txt | expand -t 4 | sed "$TR" >> $W/errors.txt
  printf "ereport calls in the backend %s  elog calls %s\n" "$(grep -rh 'ereport(' $T/src/backend --include=*.c | grep -c '')" "$(grep -rh 'elog(' $T/src/backend --include=*.c | grep -c '')" >> $W/errors.txt
  
  cd $W
  ls *.txt | paste -sd" " -
checks:
  - name: "the process in the tree"
    run: cd /home/learner/lab/hw-t1 && test -s files.txt && cat files.txt
    expect: |
      === the process in the tree
        1029 doc/src/sgml/sources.sgml
         362 doc/src/sgml/problems.sgml
         672 doc/src/sgml/docguide.sgml
         259 src/tools/RELEASE_CHANGES
         171 src/tools/pgindent/README
          95 src/tools/ci/README
          91 .cirrus.yml
         143 .cirrus.star
         962 .cirrus.tasks.yml
         419 src/tools/git_changelog
         134 src/tools/add_commit_links.pl
         119 src/tools/version_stamp.pl
          75 src/tools/copyright.pl
        4531 total
      --- the project tooling
      entries under src/tools 38
      PerfectHash.pm RELEASE_CHANGES add_commit_links.pl ccsym
      check_bison_recursion.pl ci codelines copyright.pl darwin_sysroot editors
      find_badmacros find_meson find_static find_typedef gen_export.pl
      gen_keywordlist.pl generate_editorconfig.py git-external-diff
      git_changelog ifaddrs install_files make_ctags make_etags make_mkid
      mark_pgdllimport.pl msvc_gendef.pl perlcheck pg_bsd_indent pgflex
      pginclude pgindent pgtest rcgen testint128.c testwrap valgrind.supp
      version_stamp.pl win32tzlist.pl
      --- the coding conventions chapter
      6:  <sect1 id="source-format">
      89:  <sect1 id="error-message-reporting">
      440:  <sect1 id="error-style-guide">
      903:  <sect1 id="source-conventions">
      style guide lines 463  subsections 25
  - name: "how the code is written"
    run: cd /home/learner/lab/hw-t1 && test -s format.txt && cat format.txt
    expect: |
      === how the code is written
      Source code formatting uses 4 column tab spacing, with tabs preserved
      (i.e., tabs are not expanded to spaces). Each logical indentation level is
      one additional tab stop.
      Layout rules (brace positioning, etc.) follow BSD conventions. In
      particular, curly braces for the controlled blocks of if, while, switch,
      etc. go on their own lines.
      Limit line lengths so that the code is readable in an 80-column window.
      (This doesn't mean that you must never go past 80 columns. For instance,
      breaking a long error message string in arbitrary places just to keep the
      code within 80 columns is probably not a net gain in readability.)
      To maintain a consistent coding style, do not use C++ style comments (//
      comments). pgindent will replace them with /* ... */.
      --- comments, and whose job formatting is
      The preferred style for multi-line comment blocks is
      /* * comment text begins here * and continues here */
      Note that comment blocks that begin in column 1 will be preserved as-is by
      pgindent, but it will re-flow indented comment blocks as though they were
      plain text. If you want to preserve the line breaks in an indented block,
      add dashes like this:
      /*---------- * comment text begins here * and continues here *---------- */
      While submitted patches do not absolutely have to follow these formatting
      rules, it's a good idea to do so. Your code will get run through pgindent
      before the next release, so there's no point in making it look nice under
      some other set of formatting conventions. A good rule of thumb for patches
      is make the new code look like the existing code around it.
      The src/tools/editors directory contains sample settings files that can be
      used with the Emacs, xemacs or vim editors to help ensure that they format
      code according to these conventions.
      If you'd like to run pgindent locally to help make your code match project
      style, see the src/tools/pgindent directory.
      The text browsing tools more and less can be invoked as:
      more -x4 less -x4
      to make them show tabs appropriately.
      --- the editor settings the chapter points at
      emacs.samples vim.samples
  - name: "the error message style guide"
    run: cd /home/learner/lab/hw-t1 && test -s style.txt && cat style.txt
    expect: |
      === the error message style guide
      2:   Error Message Style Guide
      11:   What Goes Where
      52:   Formatting
      73:   Quotation Marks
      94:   Use of Quotes
      119:   Grammar and Punctuation
      158:   Upper Case vs. Lower Case
      174:   Avoid Passive Voice
      190:   Present vs. Past Tense
      230:   Type of the Object
      244:   Brackets
      259:   Assembling Error Messages
      280:   Reasons for Errors
      295:   Function Names
      327:   Tricky Words to Avoid
      330:    Unable
      338:    Bad
      347:    Illegal
      355:    Unknown
      369:    Find vs. Exists
      381:    May vs. Can vs. Might
      393:    Contractions
      401:    Non-negative
      413:   Proper Spelling
      453:   Localization
      --- what goes where
      The primary message should be short, factual, and avoid reference to
      implementation details such as specific function names. Short means should
      fit on one line under normal conditions. Use a detail message if needed to
      keep the primary message short, or if you feel a need to mention
      implementation details such as the particular system call that failed. Both
      primary and detail messages should be factual. Use a hint message for
      suggestions about what to do to fix the problem, especially if the
      suggestion might not always be applicable.
      For example, instead of:
      IpcMemoryCreate: shmget(key=%d, size=%u, 0%o) failed: %m (plus a long
      addendum that is basically a hint)
      write:
      Primary: could not create shared memory segment: %m Detail: Failed syscall
      was shmget(key=%d, size=%u, 0%o). Hint: The addendum, written as a complete
      sentence.
      Rationale: keeping the primary message short helps keep it to the point,
      and lets clients lay out screen space on the assumption that one line is
      enough for error messages. Detail and hint messages can be relegated to a
      verbose mode, or perhaps a pop-up error-details window. Also, details and
      hints would normally be suppressed from the server log to save space.
      Reference to implementation details is best avoided since users aren't
      expected to know the details.
      --- voice and tense
      Avoid Passive Voice
      Use the active voice. Use complete sentences when there is an acting
      subject (A could not do B). Use telegram style without subject if the
      subject would be the program itself; do not use I for the program.
      Rationale: The program is not human. Don't pretend otherwise.
      Present vs. Past Tense
      Use past tense if an attempt to do something failed, but could perhaps
      succeed next time (perhaps after fixing some problem). Use present tense if
      the failure is certainly permanent.
      There is a nontrivial semantic difference between sentences of the form:
      could not open file "%s": %m
      and:
      cannot open file "%s"
      The first one means that the attempt to open the file failed. The message
      should give a reason, such as disk full or file doesn't exist. The past
      tense is appropriate because next time the disk might not be full anymore
      or the file in question might exist.
      The second form indicates that the functionality of opening the named file
      does not exist at all in the program, or that it's conceptually impossible.
      The present tense is appropriate because the condition will persist
      indefinitely.
      Rationale: Granted, the average user will not be able to draw great
      conclusions merely from the tense of the message, but since the language
      provides us with a grammar we should use it correctly.
      --- tricky words, and may against can against might
      Tricky Words to Avoid
      Unable
      Unable is nearly the passive voice. Better use cannot or could not, as
      appropriate.
      Bad
      Error messages like bad result are really hard to interpret intelligently.
      It's better to write why the result is bad, e.g., invalid format.
      Illegal
      Illegal stands for a violation of the law, the rest is invalid. Better yet,
      say why it's invalid.
      Unknown
      Try to avoid unknown. Consider error: unknown response. If you don't know
      what the response is, how do you know it's erroneous? Unrecognized is often
      a better choice. Also, be sure to include the value being complained of.
      BAD: unknown node type BETTER: unrecognized node type: 42
      May vs. Can vs. Might
      May suggests permission (e.g., "You may borrow my rake."), and has little
      use in documentation or error messages. Can suggests ability (e.g., "I can
      lift that log."), and might suggests possibility (e.g., "It might rain
      today."). Using the proper word clarifies meaning and assists translation.
      Contractions
      Avoid contractions, like can't; use cannot instead.
      Non-negative
      Avoid non-negative as it is ambiguous about whether it accepts zero. It's
      better to use greater than zero or greater than or equal to zero.
  - name: "how an error is raised"
    run: cd /home/learner/lab/hw-t1 && test -s errors.txt && cat errors.txt
    expect: |
      === how an error is raised
      ereport   elog   Error, warning, and log messages generated within the
      server code should be created using ereport, or its older cousin elog. The
      use of this function is complex enough to require some explanation.
      There are two required elements for every message: a severity level
      (ranging from DEBUG to PANIC, defined in src/include/utils/elog.h) and a
      primary message text. In addition there are optional elements, the most
      common of which is an error identifier code that follows the SQL spec's
      SQLSTATE conventions. ereport itself is just a shell macro that exists
      mainly for the syntactic convenience of making message generation look like
      a single function call in the C source code. The only parameter accepted
      directly by ereport is the severity level. The primary message text and any
      optional message elements are generated by calling auxiliary functions,
      such as errmsg, within the ereport call.
      --- one ereport in the source
      861:Datum
      862:int4div(PG_FUNCTION_ARGS)
      863:{
      864:    int32       arg1 = PG_GETARG_INT32(0);
      865:    int32       arg2 = PG_GETARG_INT32(1);
      866:    int32       result;
      867:
      868:    if (arg2 == 0)
      869:    {
      870:        ereport(ERROR,
      871:                (errcode(ERRCODE_DIVISION_BY_ZERO),
      872:                 errmsg("division by zero")));
      873:        /* ensure compiler realizes we mustn't reach the division (gcc bug) */
      874:        PG_RETURN_NULL();
      875:    }
      --- where the error code comes from
      errcodes.txt lines 501  division by zero entries 1
      168:22012    E    ERRCODE_DIVISION_BY_ZERO                                       division_by_zero
      ereport calls in the backend 6734  elog calls 3962
```

```task
id: p-hw-the-indenter-and-the-ci
title: "The indenter, and the CI"
folder: /home/learner/lab/hw-t2
timeout: 300
setup: |
  set -e
  S=/home/learner/lab/hw-src
  W=/home/learner/lab/hw-t2
  mkdir -p $S
  if [ ! -s $S/postgresql-18.6.tar.gz ]; then
    cd $S && curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz
  fi
  rm -rf $W; mkdir -p $W; cd $W
  tar xf $S/postgresql-18.6.tar.gz
goal: |
  The same tree is unpacked in this folder. `pgindent` and `pg_bsd_indent` are
  installed on this machine, so the formatting rules can be run rather than only read, and
  the CI configuration can be read whole. Nothing here needs the course cluster.
  
  Write four files in this folder.
  
  In `indent.txt`: the first ten lines of `src/tools/pgindent/README` and then its
  prerequisites, which pin one tool to one version and say why; then the line counts of the
  four files the indenter reads with the first six typedefs and the head of the exclude
  list; then which of four tools this machine has; then the contents of
  `src/tools/perlcheck` and the whole of `perltidyrc`; then the indenter's own help.
  
  In `run.txt`: a C file of your own that breaks the formatting rules, then what `pgindent
  --diff` says it would change to it, then the exit status of `pgindent --check` on it, then
  the file after the indenter has rewritten it, then `--check` again, and finally `--check`
  on a file copied straight out of the tarball.
  
  In `census.txt`: every C file in `src/backend/utils/adt`, `src/backend/access/heap`,
  `src/bin/psql` and `src/backend/commands` copied, reindented and compared with the
  original - how many were reindented and how many differ, and the file count of each of the
  four directories.
  
  In `ci.txt`: the first twenty two lines of `src/tools/ci/README`, which are the two forms
  of CI this project has; then the three cirrus files with their line counts and the comment
  at the top of the entry file that explains how the final configuration is assembled; then
  the machine templates it defines; then the computed half - the Starlark script's line
  count, its operating system and manual-trigger counts, the helper scripts, its function
  definitions, and the section that reads your commit message; then the task blocks, the
  gates and every task name with its gate.
hints:
  - 'The indenter needs the typedef list to work at all. Pass `--typedefs=` with the path to `src/tools/pgindent/typedefs.list` in the unpacked tree on every invocation.'
  - 'Write the badly formatted C file with one `printf` and a single-quoted format string holding the newlines. A brace on the wrong line, missing spaces around the operators and an unindented statement are enough to exercise every rule.'
  - 'The `--diff` output carries a timestamp and a temporary file name in its first two lines, which change on every run. Replace both header lines with fixed text so the file is the same twice.'
  - '`--check` exits 2 when something would change and 0 when nothing would. Capture the status on the line after the command, before anything else runs.'
  - 'For the census, loop over the four directories'' C files, copy each to one scratch name, indent it, and `cmp -s` it against the original. Print the counts at the end rather than one line per file.'
  - 'The Starlark section that reads the commit message is lines 88 to 122, and the task names and gates come out of one `grep -nE` over `.cirrus.tasks.yml` for the name, `only_if` and `skip` keys.'
solution: |
  cd /home/learner/lab/hw-t2
  W=/home/learner/lab/hw-t2
  T=$W/postgresql-18.6
  TD=--typedefs=$T/src/tools/pgindent/typedefs.list
  TR='s/ *$//'
  
  echo "=== what the indenter is" > $W/indent.txt
  cd $T
  sed -n "1,10p" src/tools/pgindent/README | sed "$TR" >> $W/indent.txt
  echo "--- the prerequisites" >> $W/indent.txt
  sed -n "12,28p" src/tools/pgindent/README | sed "$TR" >> $W/indent.txt
  echo "--- what it reads" >> $W/indent.txt
  wc -l src/tools/pgindent/typedefs.list src/tools/pgindent/exclude_file_patterns src/tools/pgindent/perltidyrc src/tools/perlcheck/perlcriticrc src/tools/pgindent/pgindent | expand -t 8 >> $W/indent.txt
  sed -n "1,6p" src/tools/pgindent/typedefs.list | paste -sd" " - >> $W/indent.txt
  sed -n "1,8p" src/tools/pgindent/exclude_file_patterns >> $W/indent.txt
  echo "--- what this machine has" >> $W/indent.txt
  for P in pgindent pg_bsd_indent perltidy perlcritic; do printf "%-16s %s\n" "$P" "$(command -v $P || echo MISSING)"; done >> $W/indent.txt
  echo "--- the perl side" >> $W/indent.txt
  ls src/tools/perlcheck >> $W/indent.txt
  cat src/tools/pgindent/perltidyrc >> $W/indent.txt
  echo "--- its interface" >> $W/indent.txt
  pgindent --help 2>&1 | expand -t 8 | sed "$TR" >> $W/indent.txt
  
  mkdir -p $W/fmt
  cd $W/fmt
  printf '#include "postgres.h"\nstatic int\nmy_function(int a,int b) {\n    int result;\n    if(a>b) {\nresult = a-b;\n    } else {\n        result=b-a;\n    }\n    for (int i=0;i<10;i++) result += i;\n    return result;\n}\n' > bad.c
  echo "=== a file that breaks the rules" > $W/run.txt
  cat bad.c >> $W/run.txt
  echo "--- what would change" >> $W/run.txt
  pgindent $TD --diff bad.c | sed -e "1s|.*|--- ./bad.c|" -e "2s|.*|+++ (pgindent temporary file)|" | expand -t 4 | sed "$TR" >> $W/run.txt
  echo "--- what check says before" >> $W/run.txt
  pgindent $TD --check bad.c
  printf "pgindent --check exit %s\n" "$?" >> $W/run.txt
  echo "--- indented" >> $W/run.txt
  pgindent $TD bad.c
  expand -t 4 bad.c | sed "$TR" >> $W/run.txt
  echo "--- what check says after" >> $W/run.txt
  pgindent $TD --check bad.c
  printf "pgindent --check exit %s\n" "$?" >> $W/run.txt
  echo "--- a file out of the tree, untouched" >> $W/run.txt
  cp $T/src/backend/utils/adt/int.c one.c
  pgindent $TD --check one.c
  printf "int.c from the tarball, exit %s\n" "$?" >> $W/run.txt
  
  echo "=== does the tree match its own formatter" > $W/census.txt
  N=0
  D=0
  for F in $(cd $T && ls src/backend/utils/adt/*.c src/backend/access/heap/*.c src/bin/psql/*.c src/backend/commands/*.c); do
    cp $T/$F x.c
    pgindent $TD x.c 2>/dev/null
    N=$((N+1))
    cmp -s $T/$F x.c || { D=$((D+1)); echo "differs: $F" >> $W/census.txt; }
  done
  printf "c files reindented %s  differing from the tree %s\n" "$N" "$D" >> $W/census.txt
  echo "--- the four directories measured" >> $W/census.txt
  for G in src/backend/utils/adt src/backend/access/heap src/bin/psql src/backend/commands; do printf "%-28s %s\n" "$G" "$(ls $T/$G/*.c | grep -c '')"; done >> $W/census.txt
  
  cd $T
  echo "=== the two forms of continuous integration" > $W/ci.txt
  sed -n "1,22p" src/tools/ci/README | sed "$TR" >> $W/ci.txt
  echo "--- the three files" >> $W/ci.txt
  wc -l .cirrus.yml .cirrus.star .cirrus.tasks.yml | expand -t 8 >> $W/ci.txt
  sed -n "1,24p" .cirrus.yml | sed "$TR" >> $W/ci.txt
  echo "--- the machine templates" >> $W/ci.txt
  grep -nE "^[a-z_]+:|_task_template:" .cirrus.yml | expand -t 4 | cut -c1-76 >> $W/ci.txt
  echo "--- the computed half" >> $W/ci.txt
  printf "starlark lines %s  operating systems %s  manual-trigger tasks %s  ci helper scripts %s\n" "$(grep -c '' .cirrus.star)" "$(sed -n '97,107p' .cirrus.star | grep -c ',')" "$(sed -n '76p' .cirrus.star | tr "," "\n" | grep -c '')" "$(ls src/tools/ci | grep -c '')" >> $W/ci.txt
  grep -nE "^def |^    return|load\(" .cirrus.star | expand -t 4 | cut -c1-76 >> $W/ci.txt
  sed -n "88,122p" .cirrus.star | expand -t 4 | fold -w 78 | sed "$TR" >> $W/ci.txt
  echo "--- the tasks and their gates" >> $W/ci.txt
  printf "task blocks %s  only_if gates %s  depends_on lines %s\n" "$(grep -c '^task:' .cirrus.tasks.yml)" "$(grep -c '^  only_if:' .cirrus.tasks.yml)" "$(grep -c '^  depends_on:' .cirrus.tasks.yml)" >> $W/ci.txt
  grep -nE "^ *name: |^ *only_if: |^  skip: " .cirrus.tasks.yml | expand -t 4 | cut -c1-76 >> $W/ci.txt
  
  cd $W
  rm -rf fmt
  ls *.txt | paste -sd" " -
checks:
  - name: "what the indenter is"
    run: cd /home/learner/lab/hw-t2 && test -s indent.txt && cat indent.txt
    expect: |
      === what the indenter is
      pgindent'ing the PostgreSQL source tree
      =======================================
      
      pgindent is used to maintain uniform layout style in our C and Perl code,
      and should be run for every commit. There are additional code beautification
      tasks which should be performed at least once per release cycle.
      
      You might find this blog post interesting:
      http://adpgtech.blogspot.com/2015/05/running-pgindent-on-non-core-code-or.html
      
      --- the prerequisites
      PREREQUISITES:
      
      1) Install pg_bsd_indent in your PATH.  Its source code is in the
         sibling directory src/tools/pg_bsd_indent; see the directions
         in that directory's README file.
      
      2) Install perltidy.  Please be sure it is version 20230309 (older and newer
         versions make different formatting choices, and we want consistency).
         You can get the correct version from
         https://cpan.metacpan.org/authors/id/S/SH/SHANCOCK/
         To install, follow the usual install process for a Perl module
         ("man perlmodinstall" explains it).  Or, if you have cpan installed,
         this should work:
         cpan SHANCOCK/Perl-Tidy-20230309.tar.gz
         Or if you have cpanm installed, you can just use:
         cpanm https://cpan.metacpan.org/authors/id/S/SH/SHANCOCK/Perl-Tidy-20230309.tar.gz
      
      --- what it reads
       4346 src/tools/pgindent/typedefs.list
         65 src/tools/pgindent/exclude_file_patterns
         17 src/tools/pgindent/perltidyrc
         39 src/tools/perlcheck/perlcriticrc
        449 src/tools/pgindent/pgindent
       4916 total
      ACCESS_ALLOWED_ACE ACL ACL_SIZE_INFORMATION AFFIX ASN1_INTEGER ASN1_OBJECT
      # List of filename patterns to exclude from pgindent runs
      #
      # These contain assembly code that pgindent tends to mess up.
      src/include/storage/s_lock\.h$
      src/include/port/atomics/
      #
      # These contain C++ constructs that confuse pgindent.
      src/include/jit/llvmjit\.h$
      --- what this machine has
      pgindent         /usr/local/bin/pgindent
      pg_bsd_indent    /usr/local/bin/pg_bsd_indent
      perltidy         MISSING
      perlcritic       MISSING
      --- the perl side
      find_perl_files
      perlcriticrc
      pgperlcritic
      pgperlsyncheck
      --add-whitespace
      --backup-and-modify-in-place
      --backup-file-extension=/
      --delete-old-whitespace
      --entab-leading-whitespace=4
      --keep-old-blank-lines=2
      --maximum-line-length=78
      --nooutdent-long-comments
      --nooutdent-long-quotes
      --nospace-for-semicolon
      --opening-brace-on-new-line
      --output-line-ending=unix
      --paren-tightness=2
      --paren-vertical-tightness=2
      --paren-vertical-tightness-closing=2
      --noblanks-before-comments
      --valign-exclusion-list=", = => =~ |= || && if or qw unless"
      --- its interface
      Usage:
      pgindent [OPTION]... [FILE|DIR]...
      Options:
              --help                  show this message and quit
              --commit=gitref         use files modified by the named commit
              --typedefs=FILE         file containing a list of typedefs
              --list-of-typedefs=STR  string containing typedefs, space separated
              --excludes=PATH         file containing list of filename patterns to ignore
              --indent=PATH           path to pg_bsd_indent program
              --diff                  show the changes that would be made
              --check                 exit with status 2 if any changes would be made
      The --excludes and --commit options can be given more than once.
  - name: "running it"
    run: cd /home/learner/lab/hw-t2 && test -s run.txt && cat run.txt
    expect: |
      === a file that breaks the rules
      #include "postgres.h"
      static int
      my_function(int a,int b) {
          int result;
          if(a>b) {
      result = a-b;
          } else {
              result=b-a;
          }
          for (int i=0;i<10;i++) result += i;
          return result;
      }
      --- what would change
      --- ./bad.c
      +++ (pgindent temporary file)
      @@ -1,12 +1,18 @@
       #include "postgres.h"
       static int
      -my_function(int a,int b) {
      -    int result;
      -    if(a>b) {
      -result = a-b;
      -    } else {
      -        result=b-a;
      -    }
      -    for (int i=0;i<10;i++) result += i;
      -    return result;
      +my_function(int a, int b)
      +{
      +   int         result;
      +
      +   if (a > b)
      +   {
      +       result = a - b;
      +   }
      +   else
      +   {
      +       result = b - a;
      +   }
      +   for (int i = 0; i < 10; i++)
      +       result += i;
      +   return result;
       }
      --- what check says before
      pgindent --check exit 2
      --- indented
      #include "postgres.h"
      static int
      my_function(int a, int b)
      {
          int         result;
      
          if (a > b)
          {
              result = a - b;
          }
          else
          {
              result = b - a;
          }
          for (int i = 0; i < 10; i++)
              result += i;
          return result;
      }
      --- what check says after
      pgindent --check exit 0
      --- a file out of the tree, untouched
      int.c from the tarball, exit 0
  - name: "does the tree match its own formatter"
    run: cd /home/learner/lab/hw-t2 && test -s census.txt && cat census.txt
    expect: |
      === does the tree match its own formatter
      c files reindented 189  differing from the tree 0
      --- the four directories measured
      src/backend/utils/adt        113
      src/backend/access/heap      10
      src/bin/psql                 14
      src/backend/commands         52
  - name: "the continuous integration"
    run: cd /home/learner/lab/hw-t2 && test -s ci.txt && cat ci.txt
    expect: |
      === the two forms of continuous integration
      Postgres Continuous Integration (CI)
      ====================================
      
      Postgres has two forms of CI:
      
      1) All supported branches in the main postgres repository are continuously
         tested via the buildfarm. As this covers only the main repository, it
         cannot be used during development of features.
      
         For details see https://buildfarm.postgresql.org/
      
      2) For not yet merged development work, CI can be enabled for some git hosting
         providers. This allows developers to test patches on a number of platforms
         before they are merged (or even submitted).
      
      
      Configuring CI on personal repositories
      =======================================
      
      Currently postgres contains CI support utilizing cirrus-ci. cirrus-ci
      currently is only available for github.
      
      --- the three files
         91 .cirrus.yml
        143 .cirrus.star
        962 .cirrus.tasks.yml
       1196 total
      # CI configuration file for CI utilizing cirrus-ci.org
      #
      # For instructions on how to enable the CI integration in a repository and
      # further details, see src/tools/ci/README
      #
      #
      # The actual CI tasks are defined in .cirrus.tasks.yml. To make the compute
      # resources for CI configurable on a repository level, the "final" CI
      # configuration is the combination of:
      #
      # 1) the contents of this file
      #
      # 2) computed environment variables
      #
      #    Used to enable/disable tasks based on the execution environment. See
      #    .cirrus.star: compute_environment_vars()
      #
      # 3) if defined, the contents of the file referenced by the, repository
      #    level, REPO_CI_CONFIG_GIT_URL variable (see
      #    https://cirrus-ci.org/guide/programming-tasks/#fs for the accepted
      #    format)
      #
      #    This allows running tasks in a different execution environment than the
      #    default, e.g. to have sufficient resources for cfbot.
      --- the machine templates
      31:env:
      43:cirrus_community_vm_template: &cirrus_community_vm_template
      52:default_linux_task_template: &linux_task_template
      58:default_freebsd_task_template: &freebsd_task_template
      63:default_netbsd_task_template: &netbsd_task_template
      68:default_openbsd_task_template: &openbsd_task_template
      74:default_windows_task_template: &windows_task_template
      81:default_macos_task_template: &macos_task_template
      --- the computed half
      starlark lines 143  operating systems 9  manual-trigger tasks 3  ci helper scripts 5
      10:load("cirrus", "env", "fs", "re", "yaml")
      13:def main():
      63:    return output
      66:def compute_environment_vars():
      124:    return cenv
      127:def config_from(config_src):
      143:    return config_fmt.format(config_src, config_contents)
          ###
          # Parse "ci-os-only:" tag in commit message and set
          # CI_{$OS}_ENABLED variable for each OS
      
          # We want to disable SanityCheck if testing just a specific OS. This
          # shortens push-wait-for-ci cycle time a bit when debugging operating
          # system specific failures. Just treating it as an OS in that case
          # suffices.
      
          operating_systems = [
            'compilerwarnings',
            'freebsd',
            'linux',
            'macos',
            'mingw',
            'netbsd',
            'openbsd',
            'sanitycheck',
            'windows',
          ]
          commit_message = env.get('CIRRUS_CHANGE_MESSAGE')
          match_re = r"(^|.*\n)ci-os-only: ([^\n]+)($|\n.*)"
      
          # re.match() returns an array with a tuple of (matched-string, match_1, ..
      .)
          m = re.match(match_re, commit_message)
          if m and len(m) > 0:
              os_only = m[0][2]
              os_only_list = re.split(r'[, ]+', os_only)
          else:
              os_only_list = operating_systems
      
          for os in operating_systems:
              os_enabled = os in os_only_list
              cenv['CI_{0}_ENABLED'.format(os.upper())] = os_enabled
          ###
      --- the tasks and their gates
      task blocks 8  only_if gates 6  depends_on lines 7
      69:  name: SanityCheck
      75:  skip: $CI_SANITYCHECK_ENABLED == false
      147:  name: FreeBSD - Meson
      173:  only_if: $CI_FREEBSD_ENABLED
      267:      only_if: $CI_NETBSD_ENABLED
      286:      only_if: $CI_OPENBSD_ENABLED
      424:  only_if: $CI_LINUX_ENABLED
      591:  name: macOS - Sequoia - Meson
      631:  only_if: $CI_MACOS_ENABLED
      719:  name: Windows - Server 2022, VS 2019 - Meson & ninja
      737:  only_if: $CI_WINDOWS_ENABLED
      770:  name: Windows - Server 2022, MinGW64 - Meson
      776:  only_if: $CI_MINGW_ENABLED
      826:  name: CompilerWarnings
      832:  only_if: $CI_COMPILERWARNINGS_ENABLED
```

```task
id: p-hw-one-commit-and-the-release
title: "One commit, and the release"
folder: /home/learner/lab/hw-t3
timeout: 300
setup: |
  set -e
  S=/home/learner/lab/hw-src
  W=/home/learner/lab/hw-t3
  mkdir -p $S
  if [ ! -s $S/postgresql-18.6.tar.gz ]; then
    cd $S && curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz
  fi
  if [ ! -d $S/pg/.git ]; then
    rm -rf $S/pg
    for I in 1 2 3; do
      git -c advice.detachedHead=false clone -q --depth 1 --branch REL_18_6 https://github.com/postgres/postgres.git $S/pg && break
      sleep 5
    done
    cd $S/pg && git fetch -q --deepen 200
  fi
  rm -rf $W; mkdir -p $W; cd $W
  tar xf $S/postgresql-18.6.tar.gz
  cp -a $S/pg pg
goal: |
  This folder holds the same tree and, beside it at `pg`, a clone of the public
  repository with two hundred commits of history. A tarball has files; only the history has
  the process. This task reads one commit, measures two hundred, and follows one of them
  into the release notes and out the other side into the release procedure. Nothing here
  needs the course cluster.
  
  Write four files in this folder.
  
  In `commit.txt`: which tag the clone is built from, how much history and how many
  megabytes it holds, and its tip commit; then one commit - hash
  `71ca694c73cd1a808a393b2d5076e0518404468e` - with its author and committer and both dates,
  its whole message with the addresses masked, the files its diff touches, and how many of
  its message lines are trailers.
  
  In `census.txt`: over the two hundred commits, how many carry each of eight trailers; then
  the twelve most frequent committers and the distinct counts of committers, authors and
  reviewers; then which hosts the `Discussion` links point at and three of those links in
  full; then how many of the two hundred touch a test and how many touch the documentation.
  
  In `notes.txt`: where that commit's hash appears in `release-18.sgml`; then the whole
  release note entry it belongs to, comment and rendering, with the addresses masked; then
  the header of `src/tools/add_commit_links.pl`, which lists what it requires of the file it
  edits, and the header of `src/tools/git_changelog`, which is the program that writes the
  comment it reads.
  
  In `process.txt`: the first sixteen lines of `src/tools/RELEASE_CHANGES` and its line count
  and section headers; then the header of `src/tools/version_stamp.pl`; then the opening of
  `problems.sgml` with its markup stripped, and the lines that name the three mailing lists;
  then the first twelve lines of `COPYRIGHT` with its line count, the distinct licence names
  the three engines' packages declare, and the header of `src/tools/copyright.pl`.
hints:
  - 'Mask the addresses with one `sed -E` that replaces an angle-bracketed address with fixed text. Run it on the commit message and on the release note entry, because both carry them.'
  - 'Committer names in this window include one with an accent, so pipe anything that prints a name through `iconv -f UTF-8 -t ASCII//TRANSLIT`. Write the iconv invocation out in full rather than holding it in a variable.'
  - 'The trailer counts are one loop over eight names with `grep -c` on each. The distinct counts are the same greps with the prefix stripped and `sort -u`.'
  - 'To count per commit rather than per file, print a marker line per commit with `--format` and then `--name-only`, and let one `awk` program set a flag when it sees a path it cares about and add it up when the next marker arrives.'
  - 'The entry in the release notes is lines 786 to 818, and the two scripts'' headers are lines 11 to 34 and 1 to 30 of their files.'
solution: |
  cd /home/learner/lab/hw-t3
  W=/home/learner/lab/hw-t3
  T=$W/postgresql-18.6
  D=$T/doc/src/sgml
  G=$W/pg
  H=71ca694c73cd1a808a393b2d5076e0518404468e
  MA='s/<[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+>/<email>/g'
  PB='s|</para>|\n|g; s|</title>|\n|g; s|<programlisting>|\n|g; s|</programlisting>|\n|g'
  XR='s|<xref +linkend="([^"]+)"[^>]*>|[\1]|g'
  ST='s/<[^>]*>//g'
  EN='s/&sect;/S/g; s/&mdash;/--/g; s/&ndash;/-/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g'
  TR='s/ *$//'
  AW='/^C /{if (t) nt++; if (d) nd++; t=0; d=0; n++; next} /^src\/test\/|\/t\/[^\/]*\.pl|\/expected\/|\/sql\//{t=1} /^doc\//{d=1} END{if (t) nt++; if (d) nd++; printf "commits %d  touching a test %d  touching the docs %d\n", n, nt, nd}'
  
  cd $G
  echo "=== the clone, and the tag it is built from" > $W/commit.txt
  git describe --tags >> $W/commit.txt
  printf "commits of history %s  clone megabytes %s\n" "$(git rev-list --count HEAD)" "$(du -sm $G/.git | cut -f1)" >> $W/commit.txt
  git log -1 --format="%h %ad %s" --date=short >> $W/commit.txt
  echo "--- one commit" >> $W/commit.txt
  git log -1 --format="commit   %H%nauthored %ad by %an%ncommitted %cd by %cn" --date=short $H | iconv -f UTF-8 -t ASCII//TRANSLIT >> $W/commit.txt
  echo "--- its message" >> $W/commit.txt
  git log -1 --format=%B $H | iconv -f UTF-8 -t ASCII//TRANSLIT | sed -E "$MA" | sed "$TR" >> $W/commit.txt
  echo "--- its diff" >> $W/commit.txt
  git show --stat --format= $H | sed "$TR" >> $W/commit.txt
  printf "trailer lines %s  of %s message lines\n" "$(git log -1 --format=%B $H | grep -cE '^[A-Z][a-z-]+(-[a-z]+)*: ')" "$(git log -1 --format=%B $H | grep -c '')" >> $W/commit.txt
  
  echo "=== the trailers, over 200 commits" > $W/census.txt
  for TRL in Author Reviewed-by Reported-by Discussion Backpatch-through Security Co-authored-by Tested-by; do printf "%-20s %s\n" "$TRL" "$(git log -200 --format=%B | grep -c "^$TRL:")"; done >> $W/census.txt
  echo "--- who committed them" >> $W/census.txt
  git log -200 --format="%cn" | iconv -f UTF-8 -t ASCII//TRANSLIT | sort | uniq -c | sort -rn | sed -n "1,12p" >> $W/census.txt
  printf "distinct committers %s  distinct names in Author trailers %s  distinct reviewers %s\n" "$(git log -200 --format=%cn | sort -u | grep -c '')" "$(git log -200 --format=%B | grep '^Author:' | sed 's/^Author: //' | sort -u | grep -c '')" "$(git log -200 --format=%B | grep '^Reviewed-by:' | sed 's/^Reviewed-by: //' | sort -u | grep -c '')" >> $W/census.txt
  echo "--- where the discussion was" >> $W/census.txt
  git log -200 --format=%B | grep "^Discussion:" | sed "s|.*https*://||; s|/.*||" | sort | uniq -c >> $W/census.txt
  git log -200 --format=%B | grep "^Discussion:" | sed -n "1,3p" | sed "s/^Discussion: *//" >> $W/census.txt
  echo "--- what they touched" >> $W/census.txt
  git log -200 --format="C %h" --name-only | awk "$AW" >> $W/census.txt
  
  cd $D
  echo "=== the same commit in the release notes" > $W/notes.txt
  grep -n "71ca694c7" release-18.sgml | expand -t 4 | cut -c1-96 | sed "$TR" >> $W/notes.txt
  echo "--- the whole entry" >> $W/notes.txt
  sed -n "786,818p" release-18.sgml | sed -E "$MA" | sed "$TR" >> $W/notes.txt
  echo "--- the script that places the links" >> $W/notes.txt
  sed -n "11,34p" $T/src/tools/add_commit_links.pl | expand -t 8 | sed "$TR" >> $W/notes.txt
  echo "--- the script that writes the comments" >> $W/notes.txt
  sed -n "1,30p" $T/src/tools/git_changelog | grep -v "^$" | expand -t 8 | sed "$TR" >> $W/notes.txt
  
  echo "=== the release checklist" > $W/process.txt
  sed -n "1,16p" $T/src/tools/RELEASE_CHANGES | expand -t 8 | sed "$TR" >> $W/process.txt
  printf "checklist lines %s\n" "$(grep -c '' $T/src/tools/RELEASE_CHANGES)" >> $W/process.txt
  grep -n "^====*$" -B1 $T/src/tools/RELEASE_CHANGES | grep -v "^--" | grep -v "====" | sed "$TR" >> $W/process.txt
  echo "--- the version stamper" >> $W/process.txt
  sed -n "1,24p" $T/src/tools/version_stamp.pl | grep -v "^$" | expand -t 8 | sed "$TR" >> $W/process.txt
  echo "--- how to report a problem" >> $W/process.txt
  sed -n "30,50p" problems.sgml | tr "\n" " " | tr -s " " | sed "$PB" | sed -E "$XR" | sed "$ST" | sed "$EN" | sed "s/^ *//" | grep -v "^$" | fold -s -w 76 | sed "$TR" >> $W/process.txt
  echo "--- the three lists" >> $W/process.txt
  grep -n "pgsql-bugs\|pgsql-hackers\|pgsql-docs" problems.sgml | expand -t 4 | cut -c1-90 | sed "$TR" >> $W/process.txt
  echo "--- the licence" >> $W/process.txt
  sed -n "1,12p" $T/COPYRIGHT | sed "$TR" >> $W/process.txt
  printf "licence lines %s\n" "$(grep -c '' $T/COPYRIGHT)" >> $W/process.txt
  for F in postgresql-18 mysql-server sqlite3; do printf "%s  %s distinct licences\n" "$F" "$(grep -h "^License:" /usr/share/doc/$F/copyright | sort -u | grep -c '')"; grep -h "^License:" /usr/share/doc/$F/copyright | sed "s/^License: //" | sort -u | sed "s/^/  /"; done >> $W/process.txt
  echo "--- the copyright updater" >> $W/process.txt
  sed -n "1,22p" $T/src/tools/copyright.pl | grep -v "^$" | expand -t 8 | cut -c1-80 | sed "$TR" >> $W/process.txt
  
  cd $W
  ls *.txt | paste -sd" " -
checks:
  - name: "one commit, in full"
    run: cd /home/learner/lab/hw-t3 && test -s commit.txt && cat commit.txt
    expect: |
      === the clone, and the tag it is built from
      REL_18_6
      commits of history 201  clone megabytes 43
      724edf9 2026-08-11 Stamp 18.6.
      --- one commit
      commit   71ca694c73cd1a808a393b2d5076e0518404468e
      authored 2026-08-10 by Nathan Bossart
      committed 2026-08-10 by Noah Misch
      --- its message
      psql: Don't do backquote expansion in \unrestrict.
      
      This oversight in commit 71ea0d6795 allows a malicious server to
      inject shell commands into plain-text dump output that are run at
      restore time on the machine running psql.  To fix, interpret all
      text after \unrestrict until the end of the line as its argument.
      
      Reported-by: Lucas Velgus <email>
      Reported-by: Filip Janus <email>
      Reported-by: Daniel Bakker <email>
      Author: Nathan Bossart <email>
      Reviewed-by: Robert Haas <email>
      Reviewed-by: Noah Misch <email>
      Security: CVE-2026-18408
      Backpatch-through: 14
      
      --- its diff
       doc/src/sgml/ref/psql-ref.sgml |  5 +++++
       src/bin/psql/command.c         | 10 ++++++++--
       src/bin/psql/t/001_basic.pl    |  7 +++++++
       3 files changed, 20 insertions(+), 2 deletions(-)
      trailer lines 8  of 16 message lines
  - name: "the census over two hundred commits"
    run: cd /home/learner/lab/hw-t3 && test -s census.txt && cat census.txt
    expect: |
      === the trailers, over 200 commits
      Author               149
      Reviewed-by          193
      Reported-by          123
      Discussion           167
      Backpatch-through    178
      Security             38
      Co-authored-by       10
      Tested-by            6
      --- who committed them
           36 Noah Misch
           31 Tom Lane
           22 Michael Paquier
           18 Fujii Masao
           10 Heikki Linnakangas
            8 Alvaro Herrera
            7 Richard Guo
            7 Melanie Plageman
            6 Nathan Bossart
            6 Jeff Davis
            6 David Rowley
            5 Robert Haas
      distinct committers 26  distinct names in Author trailers 77  distinct reviewers 70
      --- where the discussion was
            1 github.com
          152 postgr.es
            1 postgre.es
           13 www.postgresql.org
      https://www.postgresql.org/message-id/OS9PR01MB1317436E07D06281AD1A0452F94DD2%40OS9PR01MB13174.jpnprd01.prod.outlook.com
      https://postgr.es/m/19457-4bab15c17aea36c7@postgresql.org
      https://postgr.es/m/CADkLM=c3JivzHNXLt-X_JicYknRYwLTiOCHOPiKagm2_vdrFUg@mail.gmail.com
      --- what they touched
      commits 200  touching a test 83  touching the docs 28
  - name: "the loop back to the release notes"
    run: cd /home/learner/lab/hw-t3 && test -s notes.txt && cat notes.txt
    expect: |
      === the same commit in the release notes
      791:Branch: REL_18_STABLE [71ca694c7] 2026-08-10 06:38:13 -0700
      801:      <ulink url="&commit_baseurl;71ca694c7">&sect;</ulink>
      --- the whole entry
          <listitem>
      <!--
      Author: Nathan Bossart <email>
      Branch: master [086f6f176] 2026-08-10 06:37:50 -0700
      Branch: REL_19_STABLE [0119aa30e] 2026-08-10 06:38:06 -0700
      Branch: REL_18_STABLE [71ca694c7] 2026-08-10 06:38:13 -0700
      Branch: REL_17_STABLE [0bfac9e1f] 2026-08-10 06:38:19 -0700
      Branch: REL_16_STABLE [33d0c63fb] 2026-08-10 06:38:25 -0700
      Branch: REL_15_STABLE [df245c374] 2026-08-10 06:38:31 -0700
      Branch: REL_14_STABLE [2006fca40] 2026-08-10 06:38:37 -0700
      -->
           <para>
            Do not do backquote expansion on the argument
            of <application>psql</application>'s <command>\unrestrict</command>
            command (Nathan Bossart)
            <ulink url="&commit_baseurl;71ca694c7">&sect;</ulink>
           </para>
      
           <para>
            This oversight in the fix for CVE-2025-8714 allows a malicious
            server to inject shell commands into plain-text dump output that
            will be run at restore time on the machine
            running <application>psql</application>, the exact scenario that
            CVE-2025-8714 intended to prevent.
           </para>
      
           <para>
            The <productname>PostgreSQL</productname> Project thanks
            Lucas Velgus, Filip Janus, and Daniel Bakker
            for reporting this problem.
            (CVE-2026-18408)
           </para>
          </listitem>
      --- the script that places the links
      #
      # This script adds commit links to the release notes.
      #
      # Usage: cd to top of source tree and issue
      #       src/tools/add_commit_links.pl release_notes_file
      #
      # The script can add links for release note items that lack them, and update
      # those that have them.  The script is sensitive to the release note file being
      # in a specific format:
      #
      #  * File name contains the major version number preceded by a dash
      #    and followed by a period
      #  * Commit text is generated by src/tools/git_changelog
      #  * SGML comments around commit text start in the first column
      #  * The commit item title ends with an attribution that ends with
      #    a closing parentheses
      #  * previously added URL link text is unmodified
      #  * a "<para>" follows the commit item title
      #
      # The major version number is used to select the commit hash for minor
      # releases.  An error will be generated if valid commits are found but
      # no proper location for the commit links is found.
      
      use strict;
      --- the script that writes the comments
      #!/usr/bin/perl
      # Copyright (c) 2021-2025, PostgreSQL Global Development Group
      #
      # src/tools/git_changelog
      #
      # Display all commits on active branches, merging together commits from
      # different branches that occur close together in time and with identical
      # log messages.
      #
      # By default, commits are annotated with branch and release info thus:
      # Branch: REL8_3_STABLE Release: REL8_3_2 [92c3a8004] 2008-03-29 00:15:37 +0000
      # This shows that the commit on REL8_3_STABLE was released in 8.3.2.
      # Commits on master will usually instead have notes like
      # Branch: master Release: REL8_4_BR [6fc9d4272] 2008-03-29 00:15:28 +0000
      # showing that this commit is ancestral to release branches 8.4 and later.
      # If no Release: marker appears, the commit hasn't yet made it into any
      # release.
      #
      # The --brief option shortens that to a format like:
      # YYYY-MM-DD [hash] abbreviated commit subject line
      # Since the branch isn't shown, this is mainly useful in conjunction
      # with --master-only.
      #
      # Most of the time, matchable commits occur in the same order on all branches,
      # and we print them out in that order.  However, if commit A occurs before
      # commit B on branch X and commit B occurs before commit A on branch Y, then
      # there's no ordering which is consistent with both branches.  In such cases
      # we sort a merged commit according to its timestamp on the newest branch
  - name: "the checklist, and the licence"
    run: cd /home/learner/lab/hw-t3 && test -s process.txt && cat process.txt
    expect: |
      === the release checklist
      For All Releases (major, minor, beta, RC)
      ================
      
      * Release version number changes
              o run src/tools/version_stamp.pl, then run autoconf
                (by packager) (beta)
      
      * Release notes
              o run git log and, if useful, src/tools/git_changelog
              o update doc/src/sgml/release-NN.sgml in relevant branches
              o run spellchecker on result
              o add SGML markup
              o run src/tools/add_commit_links.pl
      
      * Update timezone data to match latest IANA timezone database and new
        Windows releases, if any (see src/timezone/README)
      checklist lines 259
      1-For All Releases (major, minor, beta, RC)
      30-For Major Releases
      65-Pre-Beta Tasks
      86-Starting a New Development Cycle
      131-Creating Back-Branch Release Notes
      158-Retiring a Branch
      175-Major Version
      198-Minor Version
      220-Minimizing Changes
      --- the version stamper
      #! /usr/bin/perl
      #################################################################
      # version_stamp.pl -- update version stamps throughout the source tree
      #
      # Copyright (c) 2008-2025, PostgreSQL Global Development Group
      #
      # src/tools/version_stamp.pl
      #################################################################
      #
      # This script updates the version stamp in configure.ac, and also in assorted
      # other files wherein it's not convenient to obtain the version number from
      # configure's output.  Note that you still have to run autoconf afterward
      # to regenerate configure from the updated configure.ac.
      #
      # Usage: cd to top of source tree and issue
      #       src/tools/version_stamp.pl MINORVERSION
      # where MINORVERSION can be a minor release number (0, 1, etc), or
      # "devel", "alphaN", "betaN", "rcN".
      #
      use strict;
      use warnings FATAL => 'all';
      --- how to report a problem
      Identifying Bugs
      Before you report a bug, please read and re-read the documentation to
      verify that you can really do whatever it is you are trying. If it is not
      clear from the documentation whether you can do something or not, please
      report that too; it is a bug in the documentation. If it turns out that a
      program does something different from what the documentation says, that is
      a bug. That might include, but is not limited to, the following
      circumstances:    A program terminates with a fatal signal or an operating
      system error message that would point to a problem in the program. (A
      counterexample might be a disk full message, since you have to fix that
      yourself.)
      --- the three lists
      299:   <email>pgsql-bugs@lists.postgresql.org</email>.
      309:   <email>pgsql-bugs@lists.postgresql.org</email> mailing list.
      315:   <literal>pgsql-bugs</literal>.  Security issues can be
      330:   the developers' mailing list <email>pgsql-hackers@lists.postgresql.org</email>.
      334:   discussion about your bug report on <literal>pgsql-hackers</literal>,
      340:   is the documentation mailing list <email>pgsql-docs@lists.postgresql.org</email>.
      347:   send mail to <email>pgsql-hackers@lists.postgresql.org</email>,
      --- the licence
      PostgreSQL Database Management System
      (also known as Postgres, formerly known as Postgres95)
      
      Portions Copyright (c) 1996-2026, PostgreSQL Global Development Group
      
      Portions Copyright (c) 1994, The Regents of the University of California
      
      Permission to use, copy, modify, and distribute this software and its
      documentation for any purpose, without fee, and without a written agreement
      is hereby granted, provided that the above copyright notice and this
      paragraph and the following two paragraphs appear in all copies.
      
      licence lines 23
      postgresql-18  11 distinct licences
        BSD-2-clause
        BSD-3-Clause
        BSD-3-clause
        Custom-Unicode
        Custom-pg_dump
        Custom-regex
        PostgreSQL
        PostgreSQL and Custom-regex and Tcl
        Tcl
        double-metaphone
        nagaysau-ishii
      mysql-server  10 distinct licences
        BSD-2-clause
        BSD-3-clause
        BSD-3-clause and GPL-2
        Boost-1.0
        GPL-2
        GPL-2+
        ISC
        LGPL
        public-domain
        zlib/libpng
      sqlite3  2 distinct licences
        GPL-2+
        public-domain
      --- the copyright updater
      #!/usr/bin/perl
      #################################################################
      # copyright.pl -- update copyright notices throughout the source tree, idempoten
      #
      # Copyright (c) 2011-2025, PostgreSQL Global Development Group
      #
      # src/tools/copyright.pl
      #
      # FYI, Tie adds a trailing newline on the last line if missing.
      #################################################################
      use strict;
      use warnings FATAL => 'all';
      use File::Find;
      use File::Basename;
      use Tie::File;
      my $pgdg = 'PostgreSQL Global Development Group';
      my $cc = 'Copyright \(c\)';
      my $ccliteral = 'Copyright (c)';
```
