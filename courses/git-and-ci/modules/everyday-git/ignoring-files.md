---
id: ignoring-files
title: Ignoring files
summary: "Build output, editor backups and local settings do not belong in a repository, and a project that lists them as untracked trains you to stop reading git status. Write the patterns that hide them, keep the rules that are nobody else's business out of the committed file, and use git check-ignore -v to find out which rule in which file decided a path."
minutes: 40
objectives:
  - Write gitignore patterns for files, suffixes, directories and anchored paths
  - Find which file and line decided a path with git check-ignore -v
  - Keep a local-only rule in the repository exclude file or a global exclude file
  - List what is currently being ignored with git ls-files and git status
  - Explain why a pattern cannot hide a tracked file
sources:
  - title: "Pro Git, 2.2 Recording Changes - Ignoring Files"
    url: https://git-scm.com/book/en/v2/Git-Basics-Recording-Changes-to-the-Repository#_ignoring
  - title: "gitignore"
    url: https://git-scm.com/docs/gitignore
  - title: "git-check-ignore"
    url: https://git-scm.com/docs/git-check-ignore
  - title: "git-ls-files"
    url: https://git-scm.com/docs/git-ls-files
resources:
  - title: "gitignore: pattern format"
    url: https://git-scm.com/docs/gitignore#_pattern_format
    kind: reference
    note: "The authoritative list of what a pattern character means, including the three meanings of a slash and the rule about re-including files under an excluded directory."
  - title: "A collection of gitignore templates"
    url: https://github.com/github/gitignore
    kind: reference
    note: "Per-language starting points. Read one before copying it: a template written for someone else's build system will ignore paths your project tracks."
  - title: "git-sparse-checkout"
    url: https://git-scm.com/docs/git-sparse-checkout
    kind: tool
    note: "For the other problem people reach for ignore rules to solve: not checking out files that are committed, which is a different mechanism entirely."
---

## Ignoring is about one list

A repository accumulates files that are not the project: compiler output, editor backups, logs, a local settings file with a port number in it. Git has no way to know they are uninteresting, so it offers every one of them in the untracked list, and a `git status` with twenty lines of noise in it is a `git status` nobody reads.

An ignore rule removes a path from that list. It is narrower than it sounds, and the limit matters more than any pattern trick:

- It affects **untracked** files only. A tracked file stays tracked, and its changes keep showing up, no matter what any pattern says.
- It is advice to porcelain commands such as `git status` and `git add`, not a permission. `git add -f` overrides it.
- It never touches content. Ignoring a file does not delete it, and unignoring one does not bring anything back.

Build a repository with something worth ignoring in it:

```console runnable
$ mkdir -p ~/lab/everyday-git/ignoring-files

$ cd ~/lab/everyday-git/ignoring-files

$ git config set --global user.name "John Doe"

$ git config set --global user.email john@example.com

$ mkdir orders

$ cd orders

$ git init -b main -q

$ printf 'sourdough 12\nrye 8\n' > recipes.txt

$ printf 'seven until two\n' > hours.txt

$ git add recipes.txt hours.txt

$ git commit -q -m "Record the first order sheet"
```

Now the files that should never be committed:

```console runnable
$ mkdir -p build/cache docs/2026 scratch

$ printf 'page 1\n' > build/report.pdf

$ printf 'warm\n' > build/cache/stamp

$ printf 'delivered 12\n' > delivery.log

$ printf 'baked 300\n' > oven.log

$ printf 'keep this\n' > keep.log

$ printf 'draft note\n' > notes.tmp

$ printf 'BAKERY_URL=http://localhost:8080\n' > .env

$ printf 'draft\n' > docs/draft.md

$ printf 'draft\n' > docs/2026/draft.md

$ printf 'an idea\n' > scratch/idea.txt

$ printf 'seven until one\n' > hours.txt.bak

$ git status --short
?? .env
?? build/
?? delivery.log
?? docs/
?? hours.txt.bak
?? keep.log
?? notes.tmp
?? oven.log
?? scratch/

$ git status --short --untracked-files=all
?? .env
?? build/cache/stamp
?? build/report.pdf
?? delivery.log
?? docs/2026/draft.md
?? docs/draft.md
?? hours.txt.bak
?? keep.log
?? notes.tmp
?? oven.log
?? scratch/idea.txt
```

Two listings of the same situation. The short form prints **`?? build/`** for a directory in which nothing at all is tracked: Git stops at the directory rather than listing eleven files inside it, because the useful next move is a decision about the whole directory. **`--untracked-files=all`** opens them, and is what you want when writing patterns, because a pattern is tested against paths, not against the summary.

## The ignore file

Patterns go in a file named `.gitignore`, one per line:

```console runnable
$ printf '%s\n' '*.log' '!keep.log' 'build/' '*.tmp' '/.env' 'docs/**/draft.md' > .gitignore

$ cat .gitignore
*.log
!keep.log
build/
*.tmp
/.env
docs/**/draft.md

$ git status --short --untracked-files=all
?? .gitignore
?? hours.txt.bak
?? keep.log
?? scratch/idea.txt
```

Eleven untracked paths became three, plus the new ignore file itself. The six lines do six different things, and `git check-ignore -v` is how to see which one claimed a path. It prints the source file, the line number, the pattern and the path, separated by tabs:

```console runnable
$ git check-ignore -v delivery.log
.gitignore:1:*.log	delivery.log

$ git check-ignore -v keep.log
.gitignore:2:!keep.log	keep.log

$ git check-ignore -v build/report.pdf
.gitignore:3:build/	build/report.pdf

$ git check-ignore -v build/cache/stamp
.gitignore:3:build/	build/cache/stamp

$ git check-ignore -v notes.tmp
.gitignore:4:*.tmp	notes.tmp

$ git check-ignore -v .env
.gitignore:5:/.env	.env

$ git check-ignore -v docs/2026/draft.md
.gitignore:6:docs/**/draft.md	docs/2026/draft.md

$ git check-ignore -v docs/draft.md
.gitignore:6:docs/**/draft.md	docs/draft.md

$ git check-ignore -v scratch/idea.txt

$ git check-ignore -v delivery.log keep.log notes.tmp
.gitignore:1:*.log	delivery.log
.gitignore:2:!keep.log	keep.log
.gitignore:4:*.tmp	notes.tmp
```

Read the nine results as a tour of the syntax:

- **`*.log`** has no slash in it, so it is matched against the file name at every level. Both `delivery.log` at the top and a `.log` file in any subdirectory would match.
- **`!keep.log`** starts with an exclamation mark, which negates. The last matching pattern in a file wins, so line 2 beats line 1 and `keep.log` stays in the untracked list.
- **`build/`** ends with a slash, so it matches a directory and nothing else. A file named `build` would not match. Everything inside matches too: both `build/report.pdf` and the deeper `build/cache/stamp` report line 3, because once Git has excluded a directory it does not look inside it.
- **`*.tmp`** is the same shape as `*.log`.
- **`/.env`** begins with a slash, which anchors it to the directory the ignore file is in. A `config/.env` would not match. Without the leading slash it would match `.env` at any depth.
- `docs/**/draft.md` has a `/**/` in the middle, which matches **zero or more** directories. That is why the same line claims both `docs/2026/draft.md` and `docs/draft.md`. If you want only the nested one, write `docs/*/draft.md`.
- **`scratch/idea.txt`** printed nothing at all. No pattern matched it, and `git check-ignore` has nothing to report.

The last command takes several paths and answers for each in the order given, which is the fastest way to check a handful at once.

## Reading the answer, including the exit status

Without `-v`, `git check-ignore` prints only the paths that are ignored, and its exit status is the answer:

```console runnable
$ git check-ignore delivery.log; echo "exit $?"
delivery.log
exit 0

$ git check-ignore keep.log; echo "exit $?"
exit 1

$ git check-ignore -v keep.log; echo "exit $?"
.gitignore:2:!keep.log	keep.log
exit 0

$ git check-ignore recipes.txt; echo "exit $?"
exit 1

$ git check-ignore --non-matching -v keep.log recipes.txt delivery.log
.gitignore:2:!keep.log	keep.log
::	recipes.txt
.gitignore:1:*.log	delivery.log
```

`git check-ignore delivery.log` prints the path and exits **0**: it is ignored. `keep.log` prints nothing and exits **1**: it is not. That makes the plain form the one to use in a script — `if git check-ignore -q "$path"` is a question with a yes or no answer.

Then read the third command again, because it is a trap worth knowing about. The same `keep.log` that exited 1 above exits **0** under `-v`. With `-v` the status reports whether a **pattern matched**, and a negative pattern is a match. A path that is not ignored can exit 0, so do not test the exit status of a verbose run.

**`--non-matching`** asks for a line per path either way. The unmatched `recipes.txt` gets **`::`** — an empty source, an empty line number and an empty pattern — which is how a tab-separated report says that nothing decided this path.

```quiz
id: ignore-check-ignore-exit
question: git check-ignore -q notes.txt exits 1. What does that tell you?
options:
  - text: No pattern marked notes.txt as ignored
    correct: true
  - The file does not exist
  - A negative pattern matched it
  - The command failed
explain: Without -v, the exit status is the answer itself, with 0 meaning ignored and 1 meaning not ignored. It says nothing about whether the file exists, since check-ignore tests paths rather than looking at the filesystem.
```

## The negation that cannot work

Negation has one limit, and it is the single most common cause of an ignore file that does not behave. Try to re-include a file from the excluded `build` directory:

```console runnable
$ printf '%s\n' '!build/report.pdf' >> .gitignore

$ git check-ignore -v build/report.pdf
.gitignore:3:build/	build/report.pdf

$ git status --short --untracked-files=all
?? .gitignore
?? hours.txt.bak
?? keep.log
?? scratch/idea.txt

$ sed -i '$d' .gitignore

$ tail -1 .gitignore
docs/**/draft.md
```

Line 7 is a later and more specific pattern, and it changed nothing: `check-ignore` still answers line 3, and `report.pdf` is still absent from the untracked list. Git excluded the whole `build` directory and never descended into it, so there was no `build/report.pdf` for line 7 to be tested against.

The rule is: **it is not possible to re-include a file if a parent directory of that file is excluded.** The way out is to exclude the contents rather than the directory, writing `build/*` with `!build/report.pdf` after it. The `sed` command above drops the useless line again.

## A pattern cannot hide a tracked file

Patterns are consulted for untracked files. Watch what happens to a `.log` file that gets committed anyway:

```console runnable
$ printf 'opened 06:00\n' > audit.log

$ git status --short
?? .gitignore
?? hours.txt.bak
?? keep.log
?? scratch/

$ git add -f audit.log

$ git status --short
A  audit.log
?? .gitignore
?? hours.txt.bak
?? keep.log
?? scratch/

$ git add .gitignore

$ git commit -q -m "Ignore build output and local scratch files"

$ git status --short
?? hours.txt.bak
?? keep.log
?? scratch/

$ git check-ignore -v audit.log

$ git check-ignore -v --no-index audit.log
.gitignore:1:*.log	audit.log

$ git ls-files
.gitignore
audit.log
hours.txt
recipes.txt
```

`git add audit.log` on its own would have refused, because `*.log` ignores it. **`-f`** says to do it anyway, and the file is staged. After the commit it is a tracked file, and `git ls-files` lists it alongside the others.

Now the two `check-ignore` runs. The first prints nothing, which looks wrong: `*.log` obviously matches the name. But `check-ignore` consults the index by design, and it answers for a tracked path that ignore rules do not apply, so there is nothing to report. **`--no-index`** tells it to pretend the index is empty and answer the pattern question anyway, which is how you find out that the file **would** be ignored if it were not tracked.

That pair is the diagnostic for the most confusing situation in this topic: someone adds a pattern, the file keeps appearing in `git status`, and the pattern looks correct. Run both forms. A path that answers only under `--no-index` is tracked, and the fix is to stop tracking it rather than to rewrite the pattern.

Also note what the pattern does not stop:

```console runnable
$ printf 'closed 18:00\n' >> audit.log

$ git status --short
 M audit.log
?? docs/
?? keep.log

$ git diff --stat
 audit.log | 1 +
 1 file changed, 1 insertion(+)

$ git restore audit.log
```

An edit to the ignored-by-pattern, tracked `audit.log` is reported like any other modification, and would be committed by `git commit -a`. *Moving and removing files* has `git rm --cached`, the command that takes a path out of the index so that the pattern finally applies to it.

```quiz
id: ignore-tracked-file
question: A file is listed in .gitignore and also committed. What does git status do with your edits to it?
options:
  - Hides them, because the file is ignored
  - text: Reports them as modifications, because ignore rules apply only to untracked files
    correct: true
  - Reports them as untracked
  - Refuses to run until the pattern is removed
explain: Ignoring only removes paths from the untracked list. A tracked file is tracked, and its modifications are reported and staged normally, which is why a pattern added after a file was committed appears to do nothing.
```

## What is being ignored

Two commands answer that, and the difference between them is which list you want:

```console runnable
$ git ls-files --ignored --exclude-standard --others
.env
build/cache/stamp
build/report.pdf
delivery.log
docs/2026/draft.md
docs/draft.md
notes.tmp
oven.log

$ git ls-files --others --exclude-standard
hours.txt.bak
keep.log
scratch/idea.txt

$ git status --short --ignored
?? hours.txt.bak
?? keep.log
?? scratch/
!! .env
!! build/
!! delivery.log
!! docs/
!! notes.tmp
!! oven.log
```

**`--others`** means files Git does not track, and **`--exclude-standard`** means apply the normal set of ignore rules. Together they are the untracked list: three paths. Adding **`--ignored`** inverts the selection to the paths those rules removed: eight, each one spelled out in full.

That first command is the audit. Run it when a build is missing a file that is in the repository on someone else's machine, or before trusting an ignore file you copied from a template, because a pattern that is slightly too broad hides exactly one file you needed and is otherwise invisible. `git status --short --ignored` shows both lists at once with **`!!`** marking the ignored ones, collapsed by directory the way `??` is.

## Rules can live in four places

`.gitignore` is the one that gets committed, which is what you want for build output: it is the same for everyone. For rules that are nobody else's business, there are files outside the project.

The repository's own exclude file applies to this clone only and is never committed:

```console runnable
$ cat .git/info/exclude
# git ls-files --others --exclude-from=.git/info/exclude
# Lines that start with '#' are comments.
# For a project mostly in C, the following would be a good set of
# exclude patterns (uncomment them if you want to use them):
# *.[oa]
# *~

$ printf 'scratch/\n' >> .git/info/exclude

$ git check-ignore -v scratch/idea.txt
.git/info/exclude:7:scratch/	scratch/idea.txt

$ git status --short
?? hours.txt.bak
?? keep.log
```

`git init` writes that file with six comment lines in it, so the pattern lands on line 7 and `check-ignore` names the file it came from. This is the right home for a scratch directory you keep inside the project: it would be rude to tell everyone else's Git about it, and it has no business in a commit.

A global file applies to every repository you work in:

```console runnable
$ printf '*.bak\n' > ~/.gitignore_global

$ git config set --global core.excludesFile ~/.gitignore_global

$ git check-ignore -v hours.txt.bak
/home/learner/.gitignore_global:1:*.bak	hours.txt.bak

$ git status --short
?? keep.log

$ git config get core.excludesFile
/home/learner/.gitignore_global
```

The **`core.excludesFile`** setting names it, and `check-ignore` prints its absolute path, so a surprising answer always identifies itself. Use it for things that follow you rather than the project: your editor's swap files, your operating system's directory metadata. Do not use it for build output, because a colleague who has not configured the same file will see a dirty status. [[configuration-and-credentials]] goes through the configuration files and their scopes.

The fourth place is another `.gitignore`, further down the tree:

```console runnable
$ printf '%s\n' '*.md' > docs/.gitignore

$ git check-ignore -v docs/draft.md
docs/.gitignore:1:*.md	docs/draft.md

$ git check-ignore -v docs/2026/draft.md
docs/.gitignore:1:*.md	docs/2026/draft.md

$ git status --short --untracked-files=all
?? docs/.gitignore
?? keep.log

$ git check-ignore -v --no-index docs/notes.md
docs/.gitignore:1:*.md	docs/notes.md
```

A `.gitignore` in `docs` applies to `docs` and everything under it, and its patterns are relative to it, so the bare `*.md` covers `docs/2026/draft.md` as well. Both paths were already ignored by the root file's line 6, yet `check-ignore` now credits `docs/.gitignore` — the deeper file wins.

The last command shows something useful about `check-ignore`: `docs/notes.md` does not exist, and it still gets an answer. The command tests paths against patterns, so you can ask about a file before writing it.

## Which rule wins

The sources are consulted from most specific to least, and the first one with a matching pattern decides. Prove it by putting competing rules in two of them:

```console runnable
$ printf '!delivery.log\n' >> .git/info/exclude

$ git check-ignore -v delivery.log
.gitignore:1:*.log	delivery.log

$ sed -i '$d' .git/info/exclude

$ printf '!oven.log\n' > ~/.gitignore_global

$ git check-ignore -v oven.log
.gitignore:1:*.log	oven.log

$ printf '*.bak\n' > ~/.gitignore_global

$ git check-ignore -v oven.log
.gitignore:1:*.log	oven.log
```

A negation in `.git/info/exclude` loses to the committed `.gitignore`, and so does one in the global file. Earlier the opposite happened: `scratch/` in `.git/info/exclude` and `*.bak` in the global file both took effect, because no `.gitignore` pattern matched those paths at all. Precedence only comes up for a path that two sources disagree about.

| Order | Source | Scope | Committed |
| --- | --- | --- | --- |
| 1 | the command line, as in `git add -f` | one command | no |
| 2 | `.gitignore` in the path's own directory | that directory and below | yes |
| 3 | `.gitignore` further up, to the top of the work tree | from there down | yes |
| 4 | `.git/info/exclude` | this clone | no |
| 5 | `core.excludesFile` | every repository you work in | no |

Within a single file, the **last** matching line wins, which is the reverse of the order between files and is why negations go after the pattern they carve out of.

A global setting outlives this lesson, so put it back before moving on:

```console runnable
$ git config get core.excludesFile
/home/learner/.gitignore_global

$ git config unset --global core.excludesFile

$ git config get core.excludesFile

$ git status --short
?? docs/
?? hours.txt.bak
?? keep.log

$ rm ~/.gitignore_global

$ git check-ignore -v hours.txt.bak
```

**`git config unset`** removes the setting. The `git config get` that follows prints nothing and exits 1, which is how it reports an unset key, and `hours.txt.bak` is back in the untracked list. The last command confirms the rule is gone, printing nothing because no pattern claims that path any more.

## Pattern syntax

| Pattern | Matches | Does not match |
| --- | --- | --- |
| `*.log` | `a.log`, `logs/b.log` | `log`, `a.log.gz` |
| `/.env` | `.env` at the top | `config/.env` |
| `build/` | the directory `build` and all of its contents | a file named `build` |
| `build` | a file or a directory named `build`, at any depth | `building` |
| `docs/*.md` | `docs/a.md` | `docs/2026/a.md` |
| `docs/**/a.md` | `docs/a.md`, `docs/2026/a.md` | `a.md` |
| `log[0-9].txt` | `log3.txt` | `log10.txt` |
| `!keep.log` | re-includes `keep.log`, unless a parent directory is excluded | |
| `# comment` | nothing; the line is a comment | |

Two details that cost people an afternoon: a `#` at the start is a comment, so a file genuinely named `#notes` needs `\#notes`; and trailing spaces are ignored unless escaped with a backslash, so a pattern that looks right but does not work is worth checking for an invisible space.

```mistakes
- **Adding a pattern for a file that is already committed.** The pattern is correct and does nothing, because ignoring applies to untracked files. Check with `git check-ignore -v --no-index`, then stop tracking the file.
- **Trying to re-include a path inside an excluded directory.** Exclude the contents with `build/*` instead of the directory with `build/`, then the negation has something to override.
- **Putting a negation before the pattern it carves out of.** Within one file the last match wins, so `!keep.log` has to come after `*.log`.
- **Writing `build` when you mean `build/`.** Without the trailing slash the pattern also matches a file of that name, which is usually harmless and occasionally surprising.
- **Expecting a `/**/` pattern to require a subdirectory.** It matches zero directories too, so `docs/**/draft.md` covers `docs/draft.md`. Write `docs/*/draft.md` for exactly one level.
- **Putting personal or machine-specific rules in the committed .gitignore.** Your editor's backup files belong in `core.excludesFile`, and a scratch directory of your own belongs in `.git/info/exclude`.
- **Trusting the exit status of a verbose check.** `git check-ignore -v` exits 0 when any pattern matched, including a negative one. Drop the `-v` when you want the yes or no answer.
- **Copying a template ignore file without reading it.** Audit the result with `git ls-files --ignored --exclude-standard --others`; a pattern that is too broad hides a file you need and nothing tells you.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own repository with expendable files in it.

```task
id: ignore-write-the-file
title: Write the ignore file
goal: |
  The button below creates `~/lab/everyday-git/ignoring-files/write`: one commit, and eight untracked paths including a `build` directory, three `.log` files, a `.tmp` file, a top-level `.env` and a `scratch` directory.

  Write a `.gitignore` that ignores the `build` directory and everything in it, every file whose name ends in `.log` **except** `keep.log`, every file whose name ends in `.tmp`, and the top-level `.env` — and nothing else. Commit it, so that the repository has two commits and the ignore file is tracked.
setup: |
  IGNORE_DIR=/home/learner/lab/everyday-git/ignoring-files/write
  IGNORE_SHAPE=junk
  @include shared/ignore-start.sh
hints:
  - 'A trailing slash makes a pattern match a directory, and a leading slash anchors it to the top.'
  - 'Negation goes after the pattern it carves out of, because the last match in a file wins.'
  - 'Check your patterns with `git check-ignore -v <path>` before committing.'
checks:
  - name: The five expendable paths are ignored
    run: cd /home/learner/lab/everyday-git/ignoring-files/write && git check-ignore build/report.pdf build/cache/stamp delivery.log notes.tmp .env
    expect: |
      build/report.pdf
      build/cache/stamp
      delivery.log
      notes.tmp
      .env
  - name: Nothing else was ignored
    run: cd /home/learner/lab/everyday-git/ignoring-files/write && git check-ignore delivery.log; git check-ignore keep.log scratch/idea.txt recipes.txt; echo end-of-list
    expect: |
      delivery.log
      end-of-list
  - name: The ignore file is committed and the untracked list is down to two
    run: cd /home/learner/lab/everyday-git/ignoring-files/write && git rev-list --count HEAD && git ls-files && git ls-files --others --exclude-standard
    expect: |
      2
      .gitignore
      hours.txt
      recipes.txt
      keep.log
      scratch/idea.txt
solution: |
  cd /home/learner/lab/everyday-git/ignoring-files/write
  printf '%s\n' 'build/' '*.log' '!keep.log' '*.tmp' '/.env' > .gitignore
  git check-ignore -v build/cache/stamp delivery.log keep.log .env
  git status --short --untracked-files=all
  git add .gitignore
  git commit -q -m 'Ignore build output and local files'
  git ls-files --others --exclude-standard
```

```task
id: ignore-keep-a-rule-local
title: Keep a rule out of the committed file
goal: |
  The repository at `~/lab/everyday-git/ignoring-files/local` already ignores `build/` and `*.tmp` through a committed `.gitignore`. It also has a `scratch` directory of your own notes, which is nobody else's business.

  Make `scratch` ignored **for this clone only**: the committed `.gitignore` must not change, and your global exclude file must not be involved. When you are done, `git check-ignore -v scratch/idea.txt` must name the file the rule lives in, and the working tree must stay clean apart from the files that were already untracked.
setup: |
  IGNORE_DIR=/home/learner/lab/everyday-git/ignoring-files/local
  IGNORE_SHAPE=excludes
  @include shared/ignore-start.sh
hints:
  - 'There is a file inside the repository metadata that holds patterns which are never committed.'
  - '`git init` fills it with comment lines, so append rather than overwrite.'
  - 'A trailing slash is enough to cover the whole directory.'
checks:
  - name: The scratch directory is ignored
    run: cd /home/learner/lab/everyday-git/ignoring-files/local && git check-ignore scratch/idea.txt
    expect: |
      scratch/idea.txt
  - name: The rule lives in the repository exclude file
    run: 'cd /home/learner/lab/everyday-git/ignoring-files/local && git check-ignore -v scratch/idea.txt | cut -f1 | cut -d: -f1'
    expect: |
      .git/info/exclude
  - name: The committed ignore file is untouched and nothing else changed
    run: cd /home/learner/lab/everyday-git/ignoring-files/local && git show HEAD:.gitignore && git status --porcelain --untracked-files=no && echo no-changes && git ls-files --others --exclude-standard
    expect: |
      build/
      *.tmp
      no-changes
      delivery.log
      oven.log
solution: |
  cd /home/learner/lab/everyday-git/ignoring-files/local
  printf 'scratch/\n' >> .git/info/exclude
  git check-ignore -v scratch/idea.txt
  git status --short
```

```task
id: ignore-audit-what-is-hidden
title: Find the file an over-broad pattern hid
goal: |
  The repository at `~/lab/everyday-git/ignoring-files/audit` has a committed `.gitignore` written in a hurry. One of its patterns is too broad: it hides `prices.csv`, which has to be in the project.

  List everything the rules are currently hiding, then get `prices.csv` committed while leaving the build output, the logs and the `.tmp` file ignored. The repository must end with three commits and a clean working tree.
setup: |
  IGNORE_DIR=/home/learner/lab/everyday-git/ignoring-files/audit
  IGNORE_SHAPE=broad
  @include shared/ignore-start.sh
hints:
  - '`git ls-files --ignored --exclude-standard --others` prints every path the rules removed.'
  - 'You can commit an ignored file by forcing it, or by narrowing the pattern that hid it.'
  - 'Check afterwards that the five other paths are still ignored.'
checks:
  - name: The price list is tracked and committed
    run: cd /home/learner/lab/everyday-git/ignoring-files/audit && git ls-files && git show HEAD:prices.csv
    expect: |
      .gitignore
      hours.txt
      prices.csv
      recipes.txt
      sourdough,3.20
      rye,2.80
  - name: The other five paths are still ignored
    run: cd /home/learner/lab/everyday-git/ignoring-files/audit && git ls-files --ignored --exclude-standard --others
    expect: |
      build/cache/stamp
      build/report.pdf
      delivery.log
      notes.tmp
      oven.log
  - name: Three commits and a clean tree
    run: cd /home/learner/lab/everyday-git/ignoring-files/audit && git rev-list --count HEAD && git status --porcelain && echo clean
    expect: |
      3
      clean
solution: |
  cd /home/learner/lab/everyday-git/ignoring-files/audit
  git ls-files --ignored --exclude-standard --others
  git check-ignore -v prices.csv
  git add -f prices.csv
  git commit -q -m 'Publish the first price list'
  git ls-files --ignored --exclude-standard --others
  git status --short
```
