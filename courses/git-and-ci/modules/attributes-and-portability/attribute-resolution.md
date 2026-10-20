---
id: attribute-resolution
title: "Attribute resolution and inspection"
summary: "An attribute is a label Git attaches to a path, and almost every per-file behaviour it has — how a file is diffed, merged, stored, exported or converted — is one of these labels being read. The rules come from several files at once and resolve by a short set of precedence rules worth knowing exactly. This lesson reads them with git check-attr, separates the four states an attribute can be in, and tracks a value back to the file and the line that set it."
minutes: 70
objectives:
  - "Ask what a path's attributes are with git check-attr, for one attribute or with --all"
  - "Distinguish the four states: set, unset, set to a value, and unspecified"
  - "Order the places rules come from, from .git/info/attributes down to the system file"
  - "Read a .gitattributes in a subdirectory, and say which paths it governs"
  - "Define and use a macro with the [attr] form"
  - "Predict which line wins when several in one file match"
  - "Query many paths at once with --stdin, and machine-readably with -z"
  - "Ask what the committed rules say, rather than the working tree's, with --cached and --source"
sources:
  - title: "gitattributes(5)"
    url: https://git-scm.com/docs/gitattributes
  - title: "git-check-attr(1)"
    url: https://git-scm.com/docs/git-check-attr
  - title: "git-config(1), core.attributesFile"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-coreattributesFile
resources:
  - title: "gitignore(5), the pattern format"
    url: https://git-scm.com/docs/gitignore#_pattern_format
    kind: reference
    note: "The same glob language attributes use, minus the negation that gitignore has and attributes do not."
  - title: "gitattributes(5), defining macro attributes"
    url: https://git-scm.com/docs/gitattributes#_defining_macro_attributes
    kind: reference
    note: "Where a macro may be defined, which is a shorter list than where it may be used."
  - title: "git-check-ignore(1)"
    url: https://git-scm.com/docs/git-check-ignore
    kind: reference
    note: "The same idea for ignore rules, with a -v that names the file and line — something check-attr does not have."
---

## Labels on paths

A great deal of what Git does to a particular file is decided by **attributes**: labels attached to paths by pattern. Whether a file is treated as text, which program renders its differences, which driver merges it, whether it is dropped from an archive, whether it goes through a conversion filter on the way in and out — all of them are attributes being looked up at the moment Git needs them.

The rules live in files called `.gitattributes`, and the rest of this module is about what the individual attributes do. This lesson is about the lookup itself: where the rules come from, how they combine, and how to ask Git what it concluded rather than working it out by reading.

The lab's repository has rules in three places at once.

```console runnable
$ pwd
/home/learner/lab/attributes-and-portability/resolution/book

$ git ls-files
.gitattributes
data/prices.csv
images/logo.png
notes/.gitattributes
notes/oven.md
notes/rack.md
yard.md

$ cat .gitattributes
*               text=auto
*.md            diff=markdown
*.csv           diff=csv merge=union
*.png           binary
[attr]recipe    diff=markdown merge=union
notes/*.md      recipe

$ cat notes/.gitattributes
*.md        diff=notes
oven.md     !diff

$ cat .git/info/attributes
*.csv diff=table
```

Seven tracked files and two of them are `.gitattributes`. The third set of rules, in `.git/info/attributes`, is not tracked and never will be: it is this clone's own, the attributes equivalent of `.git/info/exclude`.

A line is a pattern followed by attributes. `*.csv diff=csv merge=union` says that any path ending in `.csv` has `diff` set to the string `csv` and `merge` set to the string `union`. The pattern language is the one `.gitignore` uses, with one difference: there is no negation, because `!` means something else here.

## Four states

```console runnable
$ git check-attr diff yard.md notes/rack.md notes/oven.md data/prices.csv images/logo.png
yard.md: diff: markdown
notes/rack.md: diff: notes
notes/oven.md: diff: unspecified
data/prices.csv: diff: table
images/logo.png: diff: unset

$ git check-attr --all images/logo.png
images/logo.png: binary: set
images/logo.png: diff: unset
images/logo.png: merge: unset
images/logo.png: text: unset

$ git check-attr --all notes/oven.md
notes/oven.md: merge: union
notes/oven.md: text: auto
notes/oven.md: recipe: set
```

`git check-attr <attribute> <path>...` prints one line per path, and the value is one of four things.

**Set to a value** — `diff: markdown`. The line said `diff=markdown`.

**Unspecified** — `diff: unspecified`. No rule mentioned it, or a rule explicitly reset it. `notes/.gitattributes` has `oven.md !diff`, and that `!` is the reset: it does not unset the attribute, it makes it as though nothing had ever been said.

**Unset** — `diff: unset`. Something said `-diff`. That is a decision, not an absence, and it reads differently to the code asking: an unset `diff` means *do not diff this*, while an unspecified one means *no opinion, use the default*.

**Set** — `recipe: set` in the second listing. A bare attribute name with no value.

`--all` lists every attribute a path has rather than the ones you named, and it is the command to reach for when you do not yet know what you are looking for. Note what it leaves out: unspecified attributes never appear, which is why `notes/oven.md` shows no `diff` line at all.

```quiz
id: attr-unset-vs-unspecified
question: "What is the difference between an attribute that is `unset` and one that is `unspecified`?"
options:
  - text: "unset was decided with -attr and means no; unspecified means nothing was said"
    correct: true
  - "They are the same; Git prints whichever word the rule used"
  - "unset means the attribute does not exist in this version of Git"
  - "unspecified means set to the empty string"
explain: "Code that reads an attribute can tell the two apart, and for several built-in attributes they lead to different behaviour."
```

## Everything a path carries

```console runnable
$ git check-attr --all yard.md
yard.md: diff: markdown
yard.md: text: auto

$ git check-attr --all notes/rack.md
notes/rack.md: diff: notes
notes/rack.md: merge: union
notes/rack.md: text: auto
notes/rack.md: recipe: set

$ git check-attr --all data/prices.csv
data/prices.csv: diff: table
data/prices.csv: merge: union
data/prices.csv: text: auto

$ git check-attr diff merge text -- data/prices.csv
data/prices.csv: diff: table
data/prices.csv: merge: union
data/prices.csv: text: auto
```

Three files, three different sets. `yard.md` has `diff` from the root file and `text` from the `*` line. `notes/rack.md` has four, two of which came from a macro. `data/prices.csv` has `diff: table`, which is not what the root `.gitattributes` says — the next section explains that.

Naming attributes explicitly gives the same answers in the order you asked for them, and `--` separates the attribute names from the paths. Without it, a path that happens to look like an attribute name would be taken as one, so get into the habit on anything scripted.

## Macros

A macro is an attribute that stands for a list of other attributes.

```console runnable
$ git check-attr recipe diff merge text -- notes/rack.md
notes/rack.md: recipe: set
notes/rack.md: diff: notes
notes/rack.md: merge: union
notes/rack.md: text: auto

$ git check-attr recipe -- yard.md data/prices.csv
yard.md: recipe: unspecified
data/prices.csv: recipe: unspecified
```

`[attr]recipe diff=markdown merge=union` defines one, and `notes/*.md recipe` applies it. Asking for `recipe` shows it `set`, and the attributes it expands to come with it: `merge: union` arrived that way.

But `diff` on `notes/rack.md` is `notes`, not the `markdown` the macro would have given. The macro was applied by a line in the root file; `notes/.gitattributes` is closer to the file and runs later, and its `*.md diff=notes` wins. A macro is not special in the precedence order — it is shorthand that expands where it is used.

Two restrictions are worth remembering. A macro may only be **defined** in the top-level `.gitattributes`, in `.git/info/attributes`, or in the global or system file — never in a subdirectory, and never in a file that came from somebody else's commit beneath yours. And `binary` is one Git defines itself: it expands to `-diff -merge -text`, which is exactly what `images/logo.png` showed.

## Where the rules come from

```console runnable
$ git check-attr diff data/prices.csv
data/prices.csv: diff: table

$ mv .git/info/attributes .git/info/attributes.off

$ git check-attr diff data/prices.csv
data/prices.csv: diff: csv

$ mv .git/info/attributes.off .git/info/attributes

$ git check-attr diff data/prices.csv
data/prices.csv: diff: table
```

`.git/info/attributes` wins. Move it out of the way and `data/prices.csv` falls back to the root `.gitattributes` value of `csv`; put it back and `table` returns.

The full order, highest first:

`.git/info/attributes`, this clone's own rules, not tracked and not shared.

The `.gitattributes` in the directory holding the path, then its parent, and so on up to the top of the working tree. Deeper beats shallower.

The file named by `core.attributesFile`, which defaults to `$XDG_CONFIG_HOME/git/attributes` — your account's rules.

The system file, `$(prefix)/etc/gitattributes`.

Within one file, the **last** matching line wins, which is the opposite of what the directory order might lead you to expect and is the same rule `.gitignore` uses.

## An account-wide file

```console runnable
$ cat ../account-attrs
# The shape of a personal attributes file: rules that follow you between repositories.
*.md    spellcheck
*.txt   text

$ git check-attr --all yard.md
yard.md: diff: markdown
yard.md: text: auto

$ git -c core.attributesFile=../account-attrs check-attr --all yard.md
yard.md: diff: markdown
yard.md: text: auto
yard.md: spellcheck: set

$ git -c core.attributesFile=../account-attrs check-attr --all notes/rack.md
notes/rack.md: diff: notes
notes/rack.md: merge: union
notes/rack.md: text: auto
notes/rack.md: spellcheck: set
notes/rack.md: recipe: set

$ git config get --default unset core.attributesFile
unset
```

`core.attributesFile` is unset here, so turning it on for one command shows precisely what it adds. `spellcheck: set` appears for both markdown files and nothing else changes — the repository's own rules sit above it, so a `*.md diff=...` in the account file would have been shadowed rather than merged.

That is the right way round. A personal attributes file is for preferences that should follow you — a diff driver for a format your editor understands, a filter you use everywhere — and the project keeps the last word on anything it has an opinion about.

```quiz
id: attr-precedence
question: "A path matches rules in `.git/info/attributes`, in the repository's top-level `.gitattributes`, and in a `.gitattributes` in its own directory. Which wins?"
options:
  - text: ".git/info/attributes, then the one in its own directory, then the top-level one"
    correct: true
  - "The top-level one, because it applies to the whole repository"
  - "The one in its own directory, because it is closest to the file"
  - "Whichever sets the most attributes"
explain: "info/attributes is the clone's own override and sits above everything the repository ships."
```

## Asking about many paths

```console runnable
$ printf "yard.md\nnotes/oven.md\ndata/prices.csv\n" | git check-attr --stdin diff
yard.md: diff: markdown
notes/oven.md: diff: unspecified
data/prices.csv: diff: table

$ printf "yard.md\nnotes/oven.md\n" | git check-attr --stdin --all
yard.md: diff: markdown
yard.md: text: auto
notes/oven.md: merge: union
notes/oven.md: text: auto
notes/oven.md: recipe: set

$ git check-attr -z diff yard.md | cat -v
yard.md^@diff^@markdown^@

$ git check-attr diff receipts/2026.md
receipts/2026.md: diff: markdown
```

`--stdin` reads paths one per line, which is what you want when the list comes from `git ls-files` or `find`. It combines with `--all`.

`-z` changes the output to NUL-separated fields — path, attribute, value, each followed by a NUL and no newlines at all — which is the form to parse. The `cat -v` is only there to make the separators visible; `^@` is how it prints a NUL.

The last line is the one that surprises people. `receipts/2026.md` does not exist, and `git check-attr` answered anyway. It is pure pattern matching against a path string: it never looks at the file system, which is what makes it safe to run over a list of paths from a commit, a diff or a plan.

## The working tree's rules, or the commit's

```console runnable
$ printf "yard.md diff=draft\n" >> .gitattributes

$ git check-attr diff yard.md
yard.md: diff: draft

$ git check-attr --cached diff yard.md
yard.md: diff: markdown

$ git check-attr --source HEAD diff yard.md
yard.md: diff: markdown

$ git checkout -- .gitattributes

$ git check-attr diff yard.md
yard.md: diff: markdown
```

`.gitattributes` is a tracked file, so there are two answers to every question: what the file on disk says, and what the committed one says. By default `git check-attr` reads the working tree. `--cached` reads the index instead, and `--source <tree>` reads a tree you name.

This matters more than it looks. A rule you have edited but not committed already applies to your own commands, and will not apply to anybody else's until you commit it. When a filter or a diff driver behaves differently for you than for a colleague on the same commit, `git check-attr --cached` against `git check-attr` is the first comparison to make.

`--source` is also how you ask about a bare repository or a commit you have not checked out, which is what a server-side hook needs.

Neither option touches `.git/info/attributes`. Only the tracked files move between the working tree, the index and a commit; this clone's own rules are not in any of them and apply to every one of these questions. If `--cached` gives an answer you did not expect, that file is the first place to look.

## Which line, and which pattern

```console runnable
$ printf "*.md audit\nyard.md -audit\n" >> .gitattributes

$ tail -2 .gitattributes
*.md audit
yard.md -audit

$ git check-attr audit yard.md notes/rack.md
yard.md: audit: unset
notes/rack.md: audit: set

$ git checkout -- .gitattributes
```

Both lines match `yard.md`, and the second one wins: within a file, later beats earlier. `notes/rack.md` matches only the first and stays `set`.

```console runnable
$ printf "notes/ diff=folder\n" >> .gitattributes

$ git check-attr diff notes/rack.md
notes/rack.md: diff: notes

$ git checkout -- .gitattributes

$ printf "**/rack.md audit\n" >> .gitattributes

$ git check-attr audit notes/rack.md yard.md
notes/rack.md: audit: set
yard.md: audit: unspecified

$ git checkout -- .gitattributes

$ printf "data/*.csv audit\n" >> notes/.gitattributes

$ git check-attr audit data/prices.csv
data/prices.csv: audit: unspecified

$ printf "data/*.csv audit\n" >> .gitattributes

$ git check-attr audit data/prices.csv
data/prices.csv: audit: set

$ git checkout -- .gitattributes notes/.gitattributes
```

Three pattern facts in one block.

`notes/` does nothing. A trailing slash makes a pattern match a directory, and attributes attach to files; the directory itself is never a path Git asks about, so the rule has no effect. This is the single most common mistake in a `.gitattributes`, because the same line in a `.gitignore` works perfectly.

`**/rack.md` matches at any depth, as it does in `.gitignore`.

A pattern containing a slash is anchored to the directory of the file it is written in. `data/*.csv` in `notes/.gitattributes` means `notes/data/*.csv`, which matches nothing here; the identical line in the top-level file matches. A pattern with no slash — `*.csv`, `rack.md` — matches at any depth below its own file.

```quiz
id: attr-trailing-slash
question: "You add `build/ export-ignore` to `.gitattributes` and nothing is excluded from the archive. Why?"
options:
  - text: "A trailing slash matches a directory, and attributes are only ever looked up for file paths"
    correct: true
  - "export-ignore cannot be applied to directories"
  - "The pattern needs to be anchored with a leading slash"
  - "The rule has to be in .git/info/attributes to affect an archive"
explain: "Write `build/**` or `build/*` instead; the directory entry itself is never asked about."
```

## Where that leaves the lab

```console runnable
$ git status --short

$ git check-attr --all yard.md notes/oven.md notes/rack.md data/prices.csv images/logo.png
yard.md: diff: markdown
yard.md: text: auto
notes/oven.md: merge: union
notes/oven.md: text: auto
notes/oven.md: recipe: set
notes/rack.md: diff: notes
notes/rack.md: merge: union
notes/rack.md: text: auto
notes/rack.md: recipe: set
data/prices.csv: diff: table
data/prices.csv: merge: union
data/prices.csv: text: auto
images/logo.png: binary: set
images/logo.png: diff: unset
images/logo.png: merge: unset
images/logo.png: text: unset
```

Nothing changed: every experiment was undone, and the last command is the full picture of what the repository's rules say about its five content files.

What to take away. `git check-attr --all <path>` answers "what does Git think about this file", and it is the first command to run whenever a per-file behaviour is not what you expected. The four states are set, unset, set-to-a-value and unspecified, and `-attr` and `!attr` mean different things. Rules come from `.git/info/attributes`, then the nearest `.gitattributes` upwards, then your account file, then the system; within a file the last match wins. Macros expand where they are used and may only be defined at the top. And a trailing slash in a pattern does nothing at all.

The glob language these patterns share with ignore rules is in [[everyday-git]]; what the individual attributes make Git store and produce is [[git-internals]].

## Practice

```task
id: attr-read-the-states
title: Ask what Git thinks
goal: |
  In the lab's `book`, write `../states.txt` with what Git says about the `diff` attribute of these five paths, asked in one command and in this order: `yard.md`, `notes/rack.md`, `notes/oven.md`, `data/prices.csv`, `images/logo.png`.

  Then write `../logo.txt` with every attribute `images/logo.png` carries.
hints:
  - '`git check-attr <attribute> <path>...` takes as many paths as you give it.'
  - 'The option that lists every attribute instead of named ones is `--all`.'
  - 'Both commands print to standard output, so a plain redirect is enough.'
setup: |
  ATTRS_DIR=/home/learner/lab/attributes-and-portability/states
  @include shared/attrs-start.sh
checks:
  - name: The four states are all there, in order
    run: "cat /home/learner/lab/attributes-and-portability/states/states.txt"
    expect: |
      yard.md: diff: markdown
      notes/rack.md: diff: notes
      notes/oven.md: diff: unspecified
      data/prices.csv: diff: table
      images/logo.png: diff: unset
  - name: And the macro Git defines itself is spelled out
    run: "cat /home/learner/lab/attributes-and-portability/states/logo.txt"
    expect: |
      images/logo.png: binary: set
      images/logo.png: diff: unset
      images/logo.png: merge: unset
      images/logo.png: text: unset
solution: |
  cd ~/lab/attributes-and-portability/states/book
  git check-attr diff yard.md notes/rack.md notes/oven.md data/prices.csv images/logo.png > ../states.txt
  git check-attr --all images/logo.png > ../logo.txt
  cat ../states.txt ../logo.txt
```

```task
id: attr-rule-for-one-folder
title: A rule for one folder only
goal: |
  In the lab's `book`, give every file under `images` the attribute `review` set to `art`, by adding a new `.gitattributes` inside that folder. Do not change either of the two `.gitattributes` files that are already there.

  Commit the new file with the message `Mark the images for art review`.

  Then write `../review.txt` with what Git says about the `review` attribute of `images/logo.png` and of `yard.md`, in that order, asked in one command.
hints:
  - 'A pattern with no slash in it matches at any depth below the file it is written in, so `*` is enough.'
  - 'An attribute with a value is written `name=value`.'
  - 'A new `.gitattributes` has to be added before it can be committed, but it applies to the working tree the moment it exists.'
setup: |
  ATTRS_DIR=/home/learner/lab/attributes-and-portability/folder
  @include shared/attrs-start.sh
checks:
  - name: The new rule reaches the images and nothing else
    run: "cat /home/learner/lab/attributes-and-portability/folder/review.txt"
    expect: |
      images/logo.png: review: art
      yard.md: review: unspecified
  - name: It is committed, and the other two files are untouched
    run: "git -C /home/learner/lab/attributes-and-portability/folder/book status --short; git -C /home/learner/lab/attributes-and-portability/folder/book log -1 --format=%s; git -C /home/learner/lab/attributes-and-portability/folder/book ls-files '*.gitattributes'"
    expect: |
      Mark the images for art review
      .gitattributes
      images/.gitattributes
      notes/.gitattributes
  - name: The committed rules agree with the working tree
    run: "git -C /home/learner/lab/attributes-and-portability/folder/book check-attr --cached review images/logo.png"
    expect: |
      images/logo.png: review: art
solution: |
  cd ~/lab/attributes-and-portability/folder/book
  printf '* review=art\n' > images/.gitattributes
  git add images/.gitattributes
  git commit -q -m 'Mark the images for art review'
  git check-attr review images/logo.png yard.md > ../review.txt
  cat ../review.txt
```

```task
id: attr-override-just-here
title: Override a rule in this clone only
goal: |
  In the lab's `book`, make `yard.md` use a `diff` driver called `review` — for this clone only, without changing any tracked file and without leaving anything for `git status` to report.

  Write `../mine.txt` with what Git now says about the `diff` attribute of `yard.md`, followed by the number of lines `git status --short` produces.

  Then find out what the repository itself says: move your override out of the way to `../away`, ask the same question into `../theirs.txt`, and put the override back, so that the rule is in force again when you are finished.
hints:
  - 'One attributes file in a repository is never tracked; it lives beside the other per-clone settings.'
  - '`wc -l` counts lines, and a clean status produces none.'
  - '`--cached` is no help here: it changes which `.gitattributes` is read, not whether this clone has rules of its own.'
setup: |
  ATTRS_DIR=/home/learner/lab/attributes-and-portability/override
  @include shared/attrs-start.sh
checks:
  - name: The override applies and the tree is clean
    run: "cat /home/learner/lab/attributes-and-portability/override/mine.txt"
    expect: |
      yard.md: diff: review
      0
  - name: Without it, the repository's own rule shows through
    run: "cat /home/learner/lab/attributes-and-portability/override/theirs.txt"
    expect: |
      yard.md: diff: markdown
  - name: The override is back, and nothing tracked was touched
    run: "git -C /home/learner/lab/attributes-and-portability/override/book check-attr diff yard.md; git -C /home/learner/lab/attributes-and-portability/override/book status --porcelain | wc -l"
    expect: |
      yard.md: diff: review
      0
solution: |
  cd ~/lab/attributes-and-portability/override/book
  printf 'yard.md diff=review\n' >> .git/info/attributes
  git check-attr diff yard.md > ../mine.txt
  git status --short | wc -l >> ../mine.txt
  mv .git/info/attributes ../away
  git check-attr diff yard.md > ../theirs.txt
  mv ../away .git/info/attributes
  cat ../mine.txt ../theirs.txt
```

```task
id: attr-last-line-wins
title: Make the later line win
goal: |
  In the lab's `book`, append two lines to the top-level `.gitattributes` so that every markdown file in the repository carries the attribute `audit` as set, except `notes/oven.md`, which must carry it as unset — not unspecified. Do not commit the change.

  Then write `../audit.txt` with what Git says about `audit` for `yard.md`, `notes/rack.md` and `notes/oven.md`, in that order, asked in one command.

  Also write `../committed.txt` with what the same question gets from the committed rules, which still know nothing about it.
hints:
  - 'A bare attribute name sets it; a name with a minus in front unsets it.'
  - 'Within one file the last matching line wins, so the order of the two lines matters.'
  - 'The committed answer comes from the index, not the working tree.'
setup: |
  ATTRS_DIR=/home/learner/lab/attributes-and-portability/lastline
  @include shared/attrs-start.sh
checks:
  - name: The second line overrides the first for one file
    run: "cat /home/learner/lab/attributes-and-portability/lastline/audit.txt"
    expect: |
      yard.md: audit: set
      notes/rack.md: audit: set
      notes/oven.md: audit: unset
  - name: The committed rules say nothing about it
    run: "cat /home/learner/lab/attributes-and-portability/lastline/committed.txt"
    expect: |
      yard.md: audit: unspecified
      notes/rack.md: audit: unspecified
      notes/oven.md: audit: unspecified
  - name: The change is in the working tree and not in a commit
    run: "git -C /home/learner/lab/attributes-and-portability/lastline/book status --short"
    expect: |
       M .gitattributes
solution: |
  cd ~/lab/attributes-and-portability/lastline/book
  printf '*.md audit\nnotes/oven.md -audit\n' >> .gitattributes
  git check-attr audit yard.md notes/rack.md notes/oven.md > ../audit.txt
  git check-attr --cached audit yard.md notes/rack.md notes/oven.md > ../committed.txt
  cat ../audit.txt ../committed.txt
```
