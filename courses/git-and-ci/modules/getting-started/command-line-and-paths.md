---
id: command-line-and-paths
title: The command line and paths
summary: "Run Git from a subdirectory and from outside the project, then target the same repository with -C or an explicit Git directory and working tree. Resolve a branch/file name collision with --, handle spaces and leading dashes, and pass quoted patterns to Git so it can select nested paths itself."
minutes: 35
objectives:
  - Find the current directory, repository root and path prefix from inside a project
  - Target a repository with git -C without moving the shell
  - Pair git --git-dir with git --work-tree to select metadata and working files explicitly
  - Use -- to distinguish paths from revisions and options
  - Quote filenames and pathspecs so the shell passes the intended arguments to Git
  - Select nested files with ordinary, glob and top-anchored pathspecs
sources:
  - title: "Pro Git, 1.4 The Command Line"
    url: https://git-scm.com/book/en/v2/Getting-Started-The-Command-Line
  - title: "git(1)"
    url: https://git-scm.com/docs/git
  - title: "gitcli"
    url: https://git-scm.com/docs/gitcli
  - title: "gitglossary: pathspec"
    url: https://git-scm.com/docs/gitglossary#def_pathspec
  - title: "git-rev-parse"
    url: https://git-scm.com/docs/git-rev-parse
resources:
  - title: "Zsh manual: Expansion"
    url: https://zsh.sourceforge.io/Doc/Release/Expansion.html
    kind: reference
    note: "The shell's own account of quoting and filename generation, including what happens before Git receives an argument."
  - title: "Software Carpentry: Navigating Files and Directories"
    url: https://swcarpentry.github.io/shell-novice/02-filedir.html
    kind: guide
    note: "A practical refresher on pwd, cd, relative paths and absolute paths if directory navigation is still new."
  - title: "Git revisions"
    url: https://git-scm.com/docs/gitrevisions
    kind: reference
    note: "The grammar for names such as HEAD, main and HEAD~1; keep it beside the pathspec reference to distinguish the two languages."
---

## The shell reads the command first

Pro Git chooses the command line because every Git operation is available there, while graphical clients expose different selections of them. It makes the same commands available regardless of which editor you prefer ([The Command Line](https://git-scm.com/book/en/v2/Getting-Started-The-Command-Line)). This lesson is about making those commands address exactly the repository and paths you intend.

When you type a command, the shell processes it before Git sees it. The shell handles quoting, redirects output and can expand filename patterns. Git then reads the arguments it received: options, revisions and pathspecs. Confusing those two steps explains many errors that look like Git has ignored a filename.

The sandbox's shell is zsh. The `$` at the start of a transcript line marks a command to type; it is not part of the command. Lines after it are output. An option such as `--short` changes a command's behavior; an argument such as `menu.txt` supplies something for the command to act on.

Make a repository with names that will force these distinctions into view. This lesson starts with no user identity configured, so set it before committing:

```console runnable
$ mkdir -p ~/lab/getting-started/command-line-and-paths

$ cd ~/lab/getting-started/command-line-and-paths

$ git config set --global user.name "John Doe"

$ git config set --global user.email john@example.com

$ mkdir bakery

$ cd bakery

$ git init -b main
Initialized empty Git repository in /home/learner/lab/getting-started/command-line-and-paths/bakery/.git/

$ mkdir -p docs/archive

$ printf 'sourdough\n' > 'menu board.txt'

$ printf 'opening notes\n' > main

$ printf 'draft\n' > ./-draft.txt

$ printf 'sourdough\n' > docs/today.txt

$ printf 'rye\n' > docs/archive/old.txt

$ printf 'Archive notes\n' > docs/archive/notes.md

$ git add .

$ git commit -m "Write the bakery notes"
[main (root-commit) 694c6bf] Write the bakery notes
 6 files changed, 6 insertions(+)
 create mode 100644 -draft.txt
 create mode 100644 docs/archive/notes.md
 create mode 100644 docs/archive/old.txt
 create mode 100644 docs/today.txt
 create mode 100644 main
 create mode 100644 menu board.txt

$ printf 'rye\n' >> docs/today.txt

$ git add docs/today.txt

$ git commit -m "Add rye to today"
[main 2909b6b] Add rye to today
 1 file changed, 1 insertion(+)
```

`mkdir -p` creates this lesson's directory, and `cd` enters it. The two `git config set --global` commands provide the author identity for this lesson. `mkdir bakery` and `cd bakery` put the project in its own directory. `git init -b main` reports the `.git` directory it created and names the initial branch `main`.

The file-writing commands are silent. `mkdir -p docs/archive` makes both nested directories; each `printf` writes one line, including its final newline, through `>` into a file. There are six paths, chosen for different reasons:

- **`menu board.txt`** contains a space. The quotes in the shell command keep it as one filename.
- **`main`** is also the branch name, which will force Git to distinguish a revision from a path.
- **`-draft.txt`** starts with a dash. The `./` spelling addresses it relative to the current directory; the file's name itself has no `./` prefix.
- **`docs/today.txt`** is one level below the project root.
- **`docs/archive/old.txt`** is two levels below it.
- **`docs/archive/notes.md`** has a different extension, so a text-file pattern should leave it out.

`git add .` stages the six files under the current directory. The first commit summary names branch **`main`**, root commit **`694c6bf`** and message **`Write the bakery notes`**. It counts six files and six inserted lines, then lists each new path with **`create mode 100644`**, the regular non-executable file mode.

The final three commands append `rye` to `docs/today.txt`, stage that path and record **`2909b6b`**, **`Add rye to today`**. Its one file and one insertion are what later distinguish the branch's history from the history of the file named `main`: only the first commit touched that file.

## Where am I, and where is the repository?

Go down into the documentation directory:

```console runnable
$ cd docs

$ pwd
/home/learner/lab/getting-started/command-line-and-paths/bakery/docs

$ git rev-parse --show-toplevel
/home/learner/lab/getting-started/command-line-and-paths/bakery

$ git rev-parse --show-prefix
docs/

$ git status --short --branch
## main
```

`cd docs` changes the shell's working directory. `pwd` prints its absolute path, ending in **`bakery/docs`**. An absolute path begins with `/` and is resolved from the filesystem root. A relative path such as `docs`, `..` or `./-draft.txt` is interpreted relative to a working directory. `..` means the parent; `.` means the current directory. `~` at the beginning of the earlier unquoted paths expands to the learner's home directory.

`git rev-parse --show-toplevel` prints a different path, ending in **`bakery`**. That is the root of this repository's working tree. Git found it by looking in the current directory and then its parents for repository metadata. You do not have to return to the root before every Git command.

`git rev-parse --show-prefix` prints **`docs/`**, the current location relative to that root. It explains where ordinary relative path arguments begin when a Git command runs here. The two answers together locate you inside the project: root plus prefix is the directory `pwd` printed.

`git status --short --branch` prints **`## main`**. The two hash marks introduce the branch information in short status; they do not represent a commit hash or a file. No file rows follow because the working tree is clean. Running status inside `docs` did not create a second repository or a branch for that directory.

## Target a repository without changing the shell

Now leave the project, but stay inside this lesson's directory:

```console runnable
$ cd ~/lab/getting-started/command-line-and-paths

$ pwd
/home/learner/lab/getting-started/command-line-and-paths

$ git status; echo "exit $?"
fatal: not a git repository (or any of the parent directories): .git
exit 128

$ git -C bakery status --short --branch
## main

$ pwd
/home/learner/lab/getting-started/command-line-and-paths
```

`pwd` shows the lesson directory, with no `bakery` suffix. Plain `git status` fails with **`fatal: not a git repository (or any of the parent directories): .git`**. Git searches upward, not down into every child directory. A repository in `bakery` does not make its parent a repository.

`echo "exit $?"` prints the status of the command immediately before it, so **`exit 128`** belongs to the failed Git invocation. The semicolon runs the echo even after the failure. An exit status is a separate result from the text printed by the command; [[debugging-and-automation]] uses it to make decisions in scripts.

`git -C bakery status --short --branch` succeeds and prints **`## main`**. `-C bakery` tells Git to act as though it had been started in that directory. It is an option to `git`, so it comes before the subcommand `status`. Git can then discover `bakery/.git` normally.

The final `pwd` is identical to the first one. `-C` changed the context of that Git invocation, not the current directory of the shell that launched it. This is useful in a script or a terminal where you need one answer from another repository and want to stay where you are.

```quiz
id: paths-discovery-and-c
question: You are in the lesson directory, and its bakery child is a repository. Why does git status fail while git -C bakery status works?
options:
  - The repository has no commits
  - text: Normal discovery searches the current directory and its parents; -C starts Git in the child repository
    correct: true
  - -C creates a temporary repository
  - Git can only run from a project's top-level directory
explain: Git does not search every descendant for a repository. -C chooses where that invocation starts, without moving the surrounding shell.
```

## Choose the metadata and working files explicitly

There is another way to target the same project. Instead of giving Git a directory to start in, name its two parts:

```console runnable
$ git --git-dir=bakery/.git --work-tree=bakery status --short --branch
## main

$ printf 'spelt\n' >> bakery/docs/today.txt

$ git -C bakery diff --stat
 docs/today.txt | 1 +
 1 file changed, 1 insertion(+)

$ git --git-dir=bakery/.git --work-tree=bakery diff --stat
 docs/today.txt | 1 +
 1 file changed, 1 insertion(+)
```

**`--git-dir=bakery/.git`** selects the metadata: objects, references, configuration and index. **`--work-tree=bakery`** selects the root of the ordinary project files. Both options appear before the subcommand, and both paths here are relative to the lesson directory where the shell is still running. The first status again prints **`## main`**.

Specifying a Git directory bypasses ordinary upward discovery. It does not, by itself, always identify the working files you mean. Pairing it with `--work-tree` removes that uncertainty for commands such as status and diff. A bare repository has no ordinary working tree; [[git-internals]] and [[hosting-and-transports]] cover that separate layout.

Append `spelt` by addressing the working file from outside the project. The two following diff commands then ask the same question by different routes. Both print:

- **`docs/today.txt | 1 +`**: one inserted line in that project-relative path.
- **`1 file changed, 1 insertion(+)`**: the total pending change.

The identical summaries establish that both invocations selected the same working files and index. Neither staged the edit or made a commit. The explicit options are useful when metadata and working files must be addressed separately; `-C` is usually the shorter spelling when you have an ordinary project directory.

A path in a shell redirection still belongs to the shell. In the `printf` command, `bakery/docs/today.txt` is interpreted from the shell's current location. Similarly, `git -C bakery log > report.txt` would run Git in `bakery` but create `report.txt` where the shell is. The `-C` option does not reach backward and change how the shell opens files.

## A branch and a file with the same name

Go back into the repository and ask for `main`:

```console runnable
$ cd bakery

$ git log --oneline main; echo "exit $?"
fatal: ambiguous argument 'main': both revision and filename
Use '--' to separate paths from revisions, like this:
'git <command> [<revision>...] -- [<file>...]'
exit 128

$ git log --oneline main --
2909b6b Add rye to today
694c6bf Write the bakery notes

$ git log --oneline -- main
694c6bf Write the bakery notes
```

The first command fails with **`fatal: ambiguous argument 'main': both revision and filename`**. Git can resolve `main` as the branch, and it can find a file with the same name. Neither interpretation is obviously a typo, so it refuses to guess. The next two lines show the repair: revisions go **before `--`**, and paths go **after it**. The bracketed terms in Git's advice are placeholders, not text to type. The printed **`exit 128`** confirms the refusal.

The two repaired commands look similar but answer different questions:

- **`git log --oneline main --`** selects the branch as a revision and supplies no path filter. It prints both commits, newest first: `2909b6b Add rye to today`, then `694c6bf Write the bakery notes`.
- **`git log --oneline -- main`** supplies no explicit revision, so the log starts at HEAD, and filters it to the path `main`. It prints only `694c6bf Write the bakery notes`, because the later rye commit did not change that file.

In both outputs, the first field is an abbreviated commit name and the rest is its subject. The difference in the number of rows comes from the question, not from a change to history. Neither log command changes the repository.

Quoting `'main'` would not resolve this ambiguity. Quotes are removed by the shell; Git would still receive the same word. The separator is an instruction to Git about how to interpret that word.

```quiz
id: paths-revision-or-file
question: A repository has both a main branch and a file named main. Which command asks for the history of that file from HEAD?
options:
  - '`git log --oneline main --`'
  - text: '`git log --oneline -- main`'
    correct: true
  - '`git log --oneline main`'
  - '`git log --oneline "main"`'
explain: A word after -- is a path filter. Putting main before -- selects the branch instead, and quoting it only affects the shell, not Git's revision/path distinction.
```

## Spaces and leading dashes are different problems

```console runnable
$ printf 'rye\n' >> 'menu board.txt'

$ git diff -- 'menu board.txt'
diff --git a/menu board.txt b/menu board.txt
index fe40ee0..7d780ff 100644
--- a/menu board.txt	
+++ b/menu board.txt	
@@ -1 +1,2 @@
 sourdough
+rye

$ printf 'ready\n' >> ./-draft.txt

$ git add -- -draft.txt

$ git status --short
M  -draft.txt
 M docs/today.txt
 M "menu board.txt"
```

Single quotes make **`menu board.txt`** one argument. Without them, the space would separate words before Git ran. Quotes do not become part of the filename. The `--` before it marks the following argument as a path, independently of the quoting.

The patch shows one line added to that file:

- **`diff --git a/menu board.txt b/menu board.txt`** labels its before and after paths. The space is part of each name.
- **`index fe40ee0..7d780ff 100644`** gives the two abbreviated content names and the regular file mode.
- **`--- a/menu board.txt`** and **`+++ b/menu board.txt`** label the old and new sides. The tab at the end of each displayed header is part of Git's output for this filename.
- **`@@ -1 +1,2 @@`** grows a one-line hunk into two lines, both starting at line 1.
- **` sourdough`** is unchanged context; **`+rye`** is the inserted line.

The next edit targets `./-draft.txt`. In this redirection the shell treats it as a filename; the leading dash is a problem when the filename is passed to a command that parses options. `git add -- -draft.txt` makes that intent explicit: `--` ends option parsing, so the next word is a path even though it starts with `-`. Quoting `'-draft.txt'` alone would still pass a leading dash to Git.

Status now has three rows:

- **`M  -draft.txt`** has the modification in the first column: the draft edit is staged.
- **` M docs/today.txt`** has it in the second column: the spelt edit remains unstaged.
- **` M "menu board.txt"`** is also unstaged. Status puts quotes around the spaced name when displaying it; those quotes are not stored in the path.

The working tree, index and HEAD are the same three areas as in the previous lesson. Correct path handling decides *which entries* a command acts on; it does not change what staging means.

## Let Git receive the pattern

A quoted pattern and an unquoted pattern can select different files:

```console runnable
$ printf '<%s>\n' *.txt
<-draft.txt>
<menu board.txt>

$ git ls-files -- '*.txt'
-draft.txt
docs/archive/old.txt
docs/today.txt
menu board.txt

$ git ls-files -- ':(glob)*.txt'
-draft.txt
menu board.txt
```

The first command is a shell experiment, not a Git command. Zsh expands unquoted **`*.txt`** against the current directory before running `printf`. The format **`<%s>\n`** prints each resulting argument between angle brackets on its own line. The two lines show two arguments: `-draft.txt` and `menu board.txt`. The generated filename containing a space remains one argument. This pattern did not descend into `docs`.

In **`git ls-files -- '*.txt'`**, the quotes prevent that shell expansion. Git receives the literal characters `*.txt` as one **pathspec**, its language for selecting paths. The command lists matching entries in the index. In this ordinary Git pathspec, `*` can match across directory separators, so the result contains four paths: the two root text files, `docs/today.txt` and `docs/archive/old.txt`. The Markdown file and the extensionless `main` do not match.

That is why simply removing the quotes changes more than the appearance of a command. Git would receive the two root filenames the shell had already selected, and it would have no pattern left with which to select the nested files. If an unquoted pattern matches nothing, zsh normally reports a shell error before Git runs at all.

Git also has a pathspec mode with different wildcard rules. **`':(glob)*.txt'`** uses the `:(glob)` prefix to request glob semantics, where a single `*` does not cross `/`. The last listing therefore contains only the two root text files. The quotes also keep the parentheses and star away from the shell's interpretation. *Ordinary pathspec* and *glob pathspec* are different Git patterns even though their endings look the same.

## Anchor a selection at the project root

A pattern can also say where to start:

```console runnable
$ cd docs

$ git ls-files --full-name -- ':(top,glob)docs/**/*.txt'
docs/archive/old.txt
docs/today.txt

$ cd ..

$ git add -- '*.txt'

$ git diff --cached --name-only
-draft.txt
docs/today.txt
menu board.txt

$ git diff --cached --stat
 -draft.txt     | 1 +
 docs/today.txt | 1 +
 menu board.txt | 1 +
 3 files changed, 3 insertions(+)
```

This invocation runs from `docs`, but the pathspec is `':(top,glob)docs/**/*.txt'`:

- **`top`** anchors the pattern at the working-tree root, irrespective of the current subdirectory.
- **`glob`** selects the slash-aware wildcard rules from the previous example.
- **`docs/`** names the directory under that root.
- `**/` matches zero or more directory levels, so both the immediate `today.txt` and the nested `archive/old.txt` qualify.
- **`*.txt`** selects the text filenames at those levels.

`--full-name` makes `git ls-files` print paths relative to the project root even though the command is running in a subdirectory. The output is therefore **`docs/archive/old.txt`** and **`docs/today.txt`**, not paths shortened relative to the current `docs` directory. The output option changes how names are printed; `top` changes where the selection begins.

Return to the root with `cd ..`, and stage the text files with a quoted ordinary pathspec. `git diff --cached --name-only` prints three changed paths: `-draft.txt`, `docs/today.txt` and `menu board.txt`. `old.txt` matched the pathspec too, but its content was unchanged, so there is no staged *difference* for it to appear in.

The final stat lists each of the three changed paths with **`1 +`** and totals **three files, three insertions**. Those are the `ready`, `spelt` and `rye` lines written earlier. Naming a pattern did not require another edit or a recursive shell command. It told Git which paths to examine, and Git updated their index entries from their current working contents.

[[inspecting-history]] applies pathspecs to larger history searches. The practical habit is already available: locate the repository, separate revisions from paths, and decide whether a wildcard should be interpreted by the shell or by Git.

```quiz
id: paths-quoted-pattern
question: Why does git ls-files -- '*.txt' include nested text files here while the shell's unquoted *.txt selects only two root files?
options:
  - Quotes make the shell search recursively
  - -- changes the current directory
  - text: Quoting passes the pattern to Git, whose ordinary pathspec wildcard can match across directories
    correct: true
  - git ls-files ignores the pattern entirely
explain: The shell expands an unquoted wildcard before Git sees it. Quoting preserves the pattern for Git; the separate :(glob) mode changes Git's own slash-matching rules.
```

```mistakes
- **Expecting Git to search down into child projects.** Ordinary discovery searches the current directory and its parents. Enter the project or name it with `-C`.
- **Putting -C after the subcommand.** It is an option to `git` itself, as are `--git-dir` and `--work-tree`; put them before `status`, `log` or `diff`.
- **Naming only metadata and guessing the working tree.** For a working-tree command with an explicit Git directory, select the matching working-tree root too.
- **Using quotes to resolve a revision/path collision.** Quotes affect the shell. `--` tells Git which arguments are paths.
- **Using quotes alone for a leading dash.** The shell passes the dash unchanged. `git add -- -draft.txt` prevents it being parsed as an option.
- **Letting the shell expand a pattern intended for Git.** An unquoted star may become a short list of root filenames before Git starts. Quote the pathspec when Git should do the selection.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task creates its own repository, with a local identity and two commits.

```task
id: paths-address-a-repository
title: Find one repository by two routes
goal: |
  The button below creates `~/lab/getting-started/command-line-and-paths/locate`.

  Work from its parent, `~/lab/getting-started/command-line-and-paths`. Using `git -C locate`, write the absolute working-tree root to `location.txt` in that parent directory.

  Write two lines to `heads.txt`, also in the parent: first HEAD's full commit name obtained through `-C`, then the same name obtained with explicit `--git-dir` and `--work-tree` options. Do not move or change the repository.
setup: |
  PATHS_REPO=/home/learner/lab/getting-started/command-line-and-paths/locate
  @include shared/pathspec-practice.sh
hints:
  - '`git -C locate rev-parse --show-toplevel` prints the root, while `rev-parse HEAD` prints the current commit.'
  - 'From the parent, the explicit paths are `--git-dir=locate/.git` and `--work-tree=locate`.'
  - 'The shell handles `>` and `>>` in its own current directory; -C does not move those output files.'
checks:
  - name: The location report names the actual working-tree root
    run: cd /home/learner/lab/getting-started/command-line-and-paths && test -s location.txt && test "$(cat location.txt)" = "$(git -C locate rev-parse --show-toplevel)" && echo same
    expect: same
  - name: Both reported commit names equal the repository's current commit
    run: cd /home/learner/lab/getting-started/command-line-and-paths && test -s heads.txt && test "$(cat heads.txt)" = "$(printf '%s\n%s' "$(git -C locate rev-parse --verify HEAD)" "$(git --git-dir=locate/.git --work-tree=locate rev-parse --verify HEAD)")" && echo same
    expect: same
solution: |
  cd /home/learner/lab/getting-started/command-line-and-paths
  git -C locate rev-parse --show-toplevel > location.txt
  git -C locate rev-parse HEAD > heads.txt
  git --git-dir=locate/.git --work-tree=locate rev-parse HEAD >> heads.txt
  cat location.txt heads.txt
```

```task
id: paths-disambiguate-main
title: Ask two different questions about main
goal: |
  The prepared repository at `~/lab/getting-started/command-line-and-paths/ambiguous` has a branch called main and a file called main. Only its first commit changes that file.

  In the parent lesson directory, write `branch-history.txt` with the subjects of all commits reachable from the main branch, newest first. Write `file-history.txt` with only the subjects of commits that changed the file main, starting from HEAD. Include no hashes or headings, and leave the repository unchanged.
setup: |
  PATHS_REPO=/home/learner/lab/getting-started/command-line-and-paths/ambiguous
  @include shared/pathspec-practice.sh
hints:
  - 'Place a revision before `--` and a path filter after it.'
  - '`--format=%s` prints each commit subject without the hash.'
checks:
  - name: The branch report contains the main branch history in order
    run: cd /home/learner/lab/getting-started/command-line-and-paths && test -s branch-history.txt && test "$(cat branch-history.txt)" = "$(git -C ambiguous log --format=%s main --)" && echo same
    expect: same
  - name: The file report contains only the history of the path main
    run: cd /home/learner/lab/getting-started/command-line-and-paths && test -s file-history.txt && test "$(cat file-history.txt)" = "$(git -C ambiguous log --format=%s -- main)" && echo same
    expect: same
solution: |
  cd /home/learner/lab/getting-started/command-line-and-paths
  git -C ambiguous log --format=%s main -- > branch-history.txt
  git -C ambiguous log --format=%s -- main > file-history.txt
  cat branch-history.txt
  cat file-history.txt
```

```task
id: paths-stage-text-files
title: Stage nested text files with one quoted pathspec
goal: |
  The button below creates `~/lab/getting-started/command-line-and-paths/selection` and edits four tracked text files, including a spaced name, a leading-dash name and nested paths. It also edits docs/archive/notes.md.

  Stage all four .txt changes using one quoted pathspec. Leave the Markdown edit unstaged and present on disk. Make no commit.
setup: |
  PATHS_DIRTY=1
  @include shared/pathspec-practice.sh
hints:
  - 'Enter the repository root before choosing the pattern.'
  - 'Quote the ordinary `*.txt` pathspec so Git receives it; the shell would otherwise expand it to root filenames.'
  - '`git diff --cached --name-only` shows the selection, while plain `git diff --name-only` shows what remains unstaged.'
checks:
  - name: Exactly the four text paths have staged differences
    run: git -C /home/learner/lab/getting-started/command-line-and-paths/selection diff --cached --name-only
    expect: |
      -draft.txt
      docs/archive/old.txt
      docs/today.txt
      menu board.txt
  - name: All text edits are staged and the Markdown edit remains only in the working tree
    run: cd /home/learner/lab/getting-started/command-line-and-paths/selection && git diff --quiet -- '*.txt' && git diff --cached --quiet -- docs/archive/notes.md && git diff --name-only
    expect: docs/archive/notes.md
  - name: The staged selection is pending above the original two-commit history
    run: cd /home/learner/lab/getting-started/command-line-and-paths/selection && test -n "$(git diff --cached --name-only)" && git rev-list --count HEAD && git log -1 --format=%s
    expect: |
      2
      Add rye to today
solution: |
  cd /home/learner/lab/getting-started/command-line-and-paths/selection
  git add -- '*.txt'
  git diff --cached --name-only
  git diff --name-only
```
