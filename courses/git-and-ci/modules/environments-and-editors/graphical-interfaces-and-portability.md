---
id: graphical-interfaces-and-portability
title: "Graphical interfaces and portability"
summary: "Git ships graphical programs it cannot always run. This lesson looks at what a machine with no desktop session actually has — `gitk`, `git gui` and `git citool` absent, `git instaweb` present but without a web server, and a diff-tool list that labels half its entries as needing a window — and then builds the terminal equivalents: `git log --graph` for the history browser, `git show-branch` for the branch comparison, `git add -p` and `git add -i` for the staging pane, and `git difftool --extcmd` for the diff viewer. It ends with the portability question underneath all of it: what Git does when there is no editor, and how `git var` tells you."
minutes: 100
objectives:
  - "Tell which of Git's graphical commands are installed on a machine and which are not"
  - "Read `git difftool --tool-help` as a list of what the current session can and cannot run"
  - "Reproduce a graphical history browser with `git log --graph` and its ordering options"
  - "Compare branches with `git show-branch` and read its two-part output"
  - "Stage selected hunks with `git add -p`, and navigate `git add -i` from a script"
  - "Run a diff tool of your own choosing with `git difftool --extcmd`"
  - "Explain what `git var GIT_EDITOR` reports when the terminal is dumb and no editor is configured"
sources:
  - title: "git-difftool(1)"
    url: https://git-scm.com/docs/git-difftool
  - title: "git-var(1)"
    url: https://git-scm.com/docs/git-var
  - title: "git-add(1)"
    url: https://git-scm.com/docs/git-add
resources:
  - title: "git-show-branch(1)"
    url: https://git-scm.com/docs/git-show-branch
    kind: reference
    note: "The branch comparison this lesson reads; its output format is explained there line by line."
  - title: "git-instaweb(1)"
    url: https://git-scm.com/docs/git-instaweb
    kind: reference
    note: "The command that would serve a repository over HTTP, if a web server were installed."
---

## What the gallery holds

```console runnable
$ cd gallery; git log --oneline --all
8c745a3 hang the framed one
5872ef8 a third pass over hall two
c2a8ee9 a frame for the big one
c4a3184 a note about opening
404d6b0 the first catalogue

$ git status --short --branch
## main
 M catalog.txt
?? scratch.txt

$ git tag --list -n1
v1              the opening
```

A repository with a side branch, a merge, an annotated tag and a dirty working tree — one modified file and one untracked file. Everything in this lesson reads or stages that state.

This is a machine with no desktop session. That is not a limitation of the sandbox so much as the normal case for a server, a build agent or a container, and the first thing to know is which of Git's own commands stop working when there is no window to draw into.

## The programs that are not here

```console runnable
$ command -v gitk git-gui wish tclsh; print "status $?"
status 1

$ git gui 2>&1 | head -4
git: 'gui' is not a git command. See 'git --help'.

The most similar commands are
	gc

$ gitk 2>&1 | head -2
(eval):1: command not found: gitk

$ git help -a | grep -E "^   (citool|gitk|gui|instaweb) "
   citool                  Graphical alternative to git-commit
   gitk                    The Git repository browser
   gui                     A portable graphical interface to Git
   instaweb                Instantly browse your working repository in gitweb

$ ls /usr/lib/git-core | grep -E "gui|gitk|instaweb"
git-instaweb

$ git help gitk 2>&1 | head -1
No manual entry for gitk

$ git instaweb 2>&1
lighttpd not found. Install lighttpd or use --httpd to specify another httpd daemon.
```

Four names appear in `git help -a` with graphical descriptions: `citool` is a graphical alternative to `git commit`, `gitk` is the repository browser, `gui` is a portable graphical interface, and `instaweb` browses the working repository in gitweb.

Three of the four are not installed. `git gui` and `git citool` are reported as not a Git command at all, because the `git-gui` package is separate from Git itself and has not been installed; Git even offers `gc` as the nearest name it knows. `gitk` is a separate program on `$PATH` rather than a subcommand, and the shell cannot find it either. The manual pages went with them — `git help gitk` says there is no manual entry.

`git instaweb` is different. It is in Git's exec path, so Git finds and runs it, and it fails one step later: it needs a web server, and lighttpd is not installed. That is a much better failure than the other three, because it tells you exactly what to install.

The pattern is worth naming. Git's graphical commands come from three different places — a separate Tcl/Tk package (`gitk`, `git gui`, `git citool`), a script in the exec path that drives other software (`git instaweb`), and the external diff and merge tools, which are nothing to do with Git at all. A machine can have any combination of the three.

## A history browser made of text

```console runnable
$ git log --graph --oneline --decorate --all
*   8c745a3 (HEAD -> main, tag: v1) hang the framed one
|\
| * c2a8ee9 (side) a frame for the big one
* | 5872ef8 a third pass over hall two
|/
* c4a3184 a note about opening
* 404d6b0 the first catalogue

$ git log --graph --oneline --date-order --all
*   8c745a3 hang the framed one
|\
* | 5872ef8 a third pass over hall two
| * c2a8ee9 a frame for the big one
|/
* c4a3184 a note about opening
* 404d6b0 the first catalogue

$ git log --graph --all --date=short --format="%h %ad %s"
*   8c745a3 2026-08-05 hang the framed one
|\
| * c2a8ee9 2026-08-03 a frame for the big one
* | 5872ef8 2026-08-04 a third pass over hall two
|/
* c4a3184 2026-08-02 a note about opening
* 404d6b0 2026-08-01 the first catalogue

$ git log --graph --oneline --simplify-by-decoration --all
* 8c745a3 hang the framed one
* c2a8ee9 a frame for the big one
* 404d6b0 the first catalogue
```

`git log --graph` is what `gitk` would have shown you, drawn in characters on the left. `--oneline --decorate --all` is the combination worth memorising: every branch and tag, one line each, with the refs marked.

The ordering matters and the graph makes it visible. By default `--graph` turns on `--topo-order`, which keeps each line of history together: the side branch is printed as one unbroken run before the output returns to the trunk. Ask for `--date-order` instead and the two branches interleave by commit time, so the third pass over hall two, made on the fourth of August, comes out above the frame made on the third. Neither is more correct; topological order answers "what happened on this branch", date order answers "what happened that week".

`--format` works with the graph as well as without it, so you can put the date beside the subject and see why the two orderings differ.

`--simplify-by-decoration` is the other half of a browser's usefulness: it keeps only the commits that a ref points at, plus the ones needed to hold the shape together. Here that is three lines instead of six, and on a real repository it is the difference between a thousand commits and the twenty that are named.

[[inspecting-history]] goes through the rest of the log options; this is the subset that replaces a window.

## Comparing branches

```console runnable
$ git show-branch
* [main] hang the framed one
 ! [side] a frame for the big one
--
-  [main] hang the framed one
*+ [side] a frame for the big one

$ git show-branch --sha1-name
* [main] hang the framed one
 ! [side] a frame for the big one
--
-  [8c745a3] hang the framed one
*+ [c2a8ee9] a frame for the big one

$ git show-branch --list
* [main] hang the framed one
  [side] a frame for the big one
```

`git show-branch` is the older, stranger tool, and it answers a question `--graph` does not: which commits are on which branches.

The output has two parts separated by a line of dashes. Above it, one line per branch, each with a marker in its own column — an asterisk for the current branch, an exclamation mark for the others. Below it, one line per commit, with the same columns: a plus means the commit is on that branch, a minus means it is a merge, and a space means it is absent. Reading down a column tells you what one branch has; reading across a row tells you which branches have one commit.

`--sha1-name` replaces each commit's branch name with an abbreviated object id, which is what you want when you are about to copy one. `--list` drops the commit section and prints only the branch headings.

## The staging pane

```console runnable
$ git diff --stat
 catalog.txt | 4 ++--
 1 file changed, 2 insertions(+), 2 deletions(-)

$ printf "y\nn\n" | git add -p catalog.txt
diff --git a/catalog.txt b/catalog.txt
index b88a1c3..facdf93 100644
--- a/catalog.txt
+++ b/catalog.txt
@@ -1,5 +1,5 @@
 hall one
-  a study in rust
+  a study in rust, sold
   the long window
 hall two
   low tide, reframed
(1/2) Stage this hunk [y,n,q,a,d,k,K,j,J,g,/,e,p,P,?]? @@ -8,5 +8,5 @@ hall three
   nightjar
   the orchard
 notes
-  lighting checked
+  lighting checked twice
   frames ordered
(2/2) Stage this hunk [y,n,q,a,d,K,J,g,/,e,p,P,?]?

$ git status --short
MM catalog.txt
?? scratch.txt

$ git diff --cached
diff --git a/catalog.txt b/catalog.txt
index b88a1c3..f5627b7 100644
--- a/catalog.txt
+++ b/catalog.txt
@@ -1,5 +1,5 @@
 hall one
-  a study in rust
+  a study in rust, sold
   the long window
 hall two
   low tide, reframed

$ git diff
diff --git a/catalog.txt b/catalog.txt
index f5627b7..facdf93 100644
--- a/catalog.txt
+++ b/catalog.txt
@@ -8,5 +8,5 @@ hall three
   nightjar
   the orchard
 notes
-  lighting checked
+  lighting checked twice
   frames ordered
```

A graphical client's best feature is usually the staging pane: a diff with a checkbox beside each hunk. `git add -p` is that, in the terminal.

The working tree here has two separate edits to `catalog.txt`, far enough apart to be two hunks. `git add -p` shows the first, asks, shows the second, asks. Answering `y` then `n` stages one and leaves the other, and `git status --short` then reports `MM` — staged changes and unstaged changes in the same file, which is exactly the state a partial stage produces.

`git diff --cached` shows what you staged; `git diff` shows what you did not. Between them they are the review that a graphical client gives you in one pane.

The prompt itself is a menu: `y` and `n` for this hunk, `a` and `d` for all the rest in this file or none of them, `q` to stop, `j` and `k` to move without deciding, `g` to jump to a numbered hunk, `/` to search, `s` to split a hunk that is too big, `e` to edit the patch by hand, and `?` for the list. Note that the first prompt offers `j` and `k` and the second does not — Git only offers moves that exist.

```console runnable
$ printf "h\nq\n" | git add -i
           staged     unstaged path
  1:        +1/-1        +1/-1 catalog.txt

*** Commands ***
  1: [s]tatus	  2: [u]pdate	  3: [r]evert	  4: [a]dd untracked
  5: [p]atch	  6: [d]iff	  7: [q]uit	  8: [h]elp
What now> status        - show paths with changes
update        - add working tree state to the staged set of changes
revert        - revert staged set of changes back to the HEAD version
patch         - pick hunks and update selectively
diff          - view diff between HEAD and index
add untracked - add contents of untracked files to the staged set of changes
*** Commands ***
  1: [s]tatus	  2: [u]pdate	  3: [r]evert	  4: [a]dd untracked
  5: [p]atch	  6: [d]iff	  7: [q]uit	  8: [h]elp
What now> Bye.
```

`git add -p` is a shortcut into `git add -i`, which has the same machinery behind a menu. The header is the useful part: a table of staged and unstaged line counts per path, which is the closest thing Git has to a graphical client's file list. The commands are numbered and named, so `5` and `patch` both reach the hunk chooser, and `q` leaves.

[[everyday-git]] uses these interactively; the point here is that they work from a script, which no graphical client does.

## Diff and merge tools

```console runnable
$ git difftool --tool-help | head -6
'git difftool --tool=<tool>' may be set to one of the following:
		nvimdiff         Use Neovim
		vimdiff          Use Vim

The following tools are valid, but not currently available:
		araxis           Use Araxis Merge (requires a graphical session)

$ git difftool --tool-help | tail -4
		xxdiff           Use xxdiff (requires a graphical session)

Some of the tools listed above only work in a windowed
environment. If run in a terminal-only session, they will fail.

$ git mergetool

This message is displayed because 'merge.tool' is not configured.
See 'git mergetool --tool-help' or 'git help config' for more details.
'git mergetool' will now attempt to use one of the following tools:
tortoisemerge emerge vimdiff nvimdiff
No files need merging

$ git difftool --no-prompt --extcmd "diff -u --label old --label new" HEAD~1 HEAD
--- old
+++ new
@@ -0,0 +1 @@
+oak, two metres, ordered
```

`git difftool --tool-help` is the best inventory of what a session can actually run. The list is in two parts: the tools that are available, and the tools that are valid but not currently available — each of those annotated with the reason, which for most of them is that they require a graphical session. The closing paragraph says it outright: some of the tools listed above only work in a windowed environment, and in a terminal-only session they will fail.

`git mergetool` with nothing to merge still prints the selection logic, which is worth seeing once: with no `merge.tool` configured it names the tools it would try, in order, and only then reports that no files need merging. The selection hint goes to standard error and the verdict to standard output, so a script that captures only one of the two sees half the story.

And `--extcmd` is the escape hatch. It ignores the configured tool entirely and runs a command of your own with the two temporary files as arguments, which means any diff program at all — including plain `diff`. Here `diff -u` with fixed labels prints the change between two commits with no tool, no configuration and no window. In a script, `--no-prompt` is the other half: it skips the launch confirmation.

## When there is no editor either

```console runnable
$ TERM=dumb git var GIT_EDITOR; print "status $?"
status 1

$ TERM=xterm git var GIT_EDITOR; print "status $?"
editor
status 0

$ TERM=dumb git commit --amend
error: Terminal is dumb, but EDITOR unset
Please supply the message using either -m or -F option.

$ git log --oneline -1
8c745a3 hang the framed one

$ git var -l | grep -E "^GIT_(PAGER|DEFAULT_BRANCH|SHELL_PATH)"
GIT_PAGER=pager
GIT_DEFAULT_BRANCH=master
GIT_SHELL_PATH=/bin/sh

$ TERM=xterm git -c core.editor="code --wait" var GIT_EDITOR
code --wait
```

The graphical question has a smaller sibling that bites far more often in automation: Git sometimes needs an editor, and there may not be one.

`git var GIT_EDITOR` asks Git what it would use. With `TERM` set to `dumb` it exits with status 1 and prints nothing at all, because Git refuses to name an editor it could not run in a terminal that cannot support one. With `TERM` set to anything real it answers `editor` — the Debian alternatives wrapper this build was compiled to prefer.

The consequence arrives as a hard error. `git commit --amend` in a dumb terminal fails with a message that names both halves of the problem — the terminal is dumb, and `EDITOR` is unset — and tells you to supply the message with `-m` or `-F` instead. Nothing is committed; the log still ends where it did. That error is one of the most common failures in a CI job, and the fix is almost always to pass the message rather than to install an editor.

`git var -l` prints everything Git would answer, which is a short list: the pager, the default branch name for a new repository, the shell Git uses to run hooks and aliases, the attribute and config file paths, and the committer and author identities. It is the fastest way to see what Git thinks its environment is.

And `-c core.editor` shows the override working: give Git an editor and it reports that editor, graphical or not. Whether the program exists is a separate question, which Git will not answer until it tries to run it. [[configuration-and-credentials]] covers where that setting is read from.

## What the manual says

```console runnable
$ MANWIDTH=78 git help log 2>/dev/null | col -bx | sed -n "/^       --graph$/,+10p"
       --graph
           Draw a text-based graphical representation of the commit history
           on the left hand side of the output. This may cause extra lines to
           be printed in between commits, in order for the graph history to
           be drawn properly. Cannot be combined with --no-walk.

           This enables parent rewriting, see History Simplification above.

           This implies the --topo-order option by default, but the
           --date-order option may also be specified.


$ MANWIDTH=78 git help add 2>/dev/null | col -bx | sed -n "/^       -p, --patch$/,+4p"
       -p, --patch
           Interactively choose hunks of patch between the index and the work
           tree and add them to the index. This gives the user a chance to
           review the difference before adding modified contents to the
           index.

$ MANWIDTH=78 git help difftool 2>/dev/null | col -bx | sed -n "/^       -x <command>, --extcmd=<command>$/,+5p"
       -x <command>, --extcmd=<command>
           Specify a custom command for viewing diffs.  git-difftool ignores
           the configured defaults and runs <command> $LOCAL $REMOTE when
           this option is specified. Additionally, $BASE is set in the
           environment.


$ MANWIDTH=78 git help var 2>/dev/null | col -bx | sed -n "/^       GIT_EDITOR$/,+8p"
       GIT_EDITOR
           Text editor for use by Git commands. The value is meant to be
           interpreted by the shell when it is used. Examples: ~/bin/vi,
           $SOME_ENVIRONMENT_VARIABLE, "C:\Program Files\Vim\gvim.exe"
           --nofork. The order of preference is $GIT_EDITOR, then core.editor
           configuration value, then $VISUAL, then $EDITOR, and then the
           default chosen at compile time, which is usually vi. The build you
           are using chose editor as the default.


$ MANWIDTH=78 git help instaweb 2>/dev/null | col -bx | sed -n "/^DESCRIPTION$/,+4p"
DESCRIPTION
       A simple script to set up gitweb and a web server for browsing the
       local repository.

OPTIONS
```

Five passages.

`git-log(1)` on `--graph`: it draws the history on the left hand side, may insert extra lines between commits to do so, enables parent rewriting, and implies `--topo-order` by default, although `--date-order` may be specified instead. That last sentence is the one this lesson demonstrated.

`git-add(1)` on `-p`: interactively choose hunks between the index and the working tree and add them to the index, which gives you a chance to review the difference before adding it.

`git-difftool(1)` on `--extcmd`: Git ignores the configured defaults and runs your command with `$LOCAL` and `$REMOTE` as arguments, with `$BASE` set in the environment as well.

`git-var(1)` on `GIT_EDITOR`, which lists the order of preference in full — `GIT_EDITOR`, then `core.editor`, then `VISUAL`, then `EDITOR`, then the compile-time default — and then tells you what the build you are running chose.

And `git-instaweb(1)`, which describes itself as a simple script to set up gitweb and a web server for browsing the local repository. It is the one graphical path on this machine that is a package install away rather than absent.

The next lesson stays in this module and goes to the editor that is installed: VS Code, and what it runs on your behalf.

```task
id: gip-draw-the-history
title: Draw the history without a window
goal: |
  `~/lab/environments-and-editors/browse` holds `gallery`, the repository with a side branch, a merge and a tag.

  Answer four questions about its shape using `git log --graph`, and write four files in the lab directory — not in the repository:

  - `tips.txt`: everything inside the brackets that decorate the newest commit, exactly as Git prints it;
  - `topo.txt`: the subject of the third line of the graph in topological order, with the graph characters stripped;
  - `dated.txt`: the subject of the third line of the same graph in date order, with the graph characters stripped;
  - `named.txt`: how many commits remain when the history is simplified to the ones a ref points at.
hints:
  - 'The decoration is printed in parentheses; `sed` can delete everything up to the first one and everything from the closing one.'
  - 'Graph characters are asterisks, pipes, slashes and spaces, so stripping everything before the first lowercase letter leaves the subject.'
  - '`--graph` turns on topological order by itself; the other ordering has to be asked for.'
  - 'Simplification by decoration has an option of its own, and the count does not need the graph.'
checks:
  - name: What the newest commit is called
    run: "cd /home/learner/lab/environments-and-editors/browse && cat tips.txt"
    expect: "HEAD -> main, tag: v1"
  - name: Topological order keeps the branch together
    run: "cd /home/learner/lab/environments-and-editors/browse && cat topo.txt"
    expect: "a frame for the big one"
  - name: Date order interleaves it
    run: "cd /home/learner/lab/environments-and-editors/browse && cat dated.txt"
    expect: "a third pass over hall two"
  - name: Only the named commits are left
    run: "cd /home/learner/lab/environments-and-editors/browse && cat named.txt"
    expect: "3"
setup: |
  GUI_DIR=/home/learner/lab/environments-and-editors/browse
  @include shared/gui-start.sh
solution: |
  B=/home/learner/lab/environments-and-editors/browse
  cd $B/gallery
  git log --graph --oneline --decorate --all | head -1 | sed "s/.*(//; s/).*//" > ../tips.txt
  git log --graph --topo-order --all --format="%s" | sed -n "3p" | sed "s/^[^a-z]*//" > ../topo.txt
  git log --graph --date-order --all --format="%s" | sed -n "3p" | sed "s/^[^a-z]*//" > ../dated.txt
  git log --oneline --simplify-by-decoration --all | wc -l > ../named.txt
```

```task
id: gip-stage-one-hunk
title: Stage one hunk and leave the other
goal: |
  `~/lab/environments-and-editors/panes` holds the same lab. `catalog.txt` has two separate edits in the working tree.

  Use the terminal's staging pane to stage the first edit and leave the second, then record what that produced. Write four files in the lab directory:

  - `short.txt`: the short status line for `catalog.txt`;
  - `staged.txt`: the added line of the staged diff, with its leading plus;
  - `unstaged.txt`: the added line of the diff that is still unstaged, with its leading plus;
  - `counts.txt`: the `catalog.txt` row of the interactive staging table, with runs of spaces and tabs collapsed to one space and no leading space.
hints:
  - '`git add -p` asks once per hunk and reads the answers from standard input, so a `printf` can supply them.'
  - 'Two hunks, two answers: one to take and one to leave.'
  - 'A file with both staged and unstaged changes gets two status letters, not one.'
  - '`git add -i` prints the table before its menu, and `q` leaves immediately.'
checks:
  - name: Both halves at once
    run: "cd /home/learner/lab/environments-and-editors/panes && cat short.txt"
    expect: "MM catalog.txt"
  - name: The half you took
    run: "cd /home/learner/lab/environments-and-editors/panes && cat staged.txt"
    expect: "+  a study in rust, sold"
  - name: The half you left
    run: "cd /home/learner/lab/environments-and-editors/panes && cat unstaged.txt"
    expect: "+  lighting checked twice"
  - name: One line changed on each side
    run: "cd /home/learner/lab/environments-and-editors/panes && cat counts.txt"
    expect: "1: +1/-1 +1/-1 catalog.txt"
setup: |
  GUI_DIR=/home/learner/lab/environments-and-editors/panes
  @include shared/gui-start.sh
solution: |
  P=/home/learner/lab/environments-and-editors/panes
  cd $P/gallery
  printf "y\nn\n" | git add -p catalog.txt > /dev/null
  git status --short catalog.txt > ../short.txt
  git diff --cached | grep "^+ " > ../staged.txt
  git diff | grep "^+ " > ../unstaged.txt
  printf "q\n" | git add -i | sed -n "2p" | sed "s/[[:space:]][[:space:]]*/ /g; s/^ //" > ../counts.txt
```

```task
id: gip-bring-your-own-viewer
title: Bring your own diff viewer
goal: |
  `~/lab/environments-and-editors/viewers` holds the same lab.

  Find out what this machine can and cannot run, then view a diff without any of it. Write four files in the lab directory:

  - `avail.txt`: the names of the diff tools that are available here, on one line;
  - `windowed.txt`: the `vscode` row of the same listing, with runs of spaces and tabs collapsed to one space and no leading space;
  - `merge.txt`: the tools `git mergetool` says it will attempt, on one line;
  - `ext.txt`: the added line, with its leading plus, of the diff between the merge commit and its first parent, produced by an external command rather than a configured tool.
hints:
  - 'The listing has two sections; the available tools are the ones above the sentence that introduces the rest.'
  - 'Each row is indented with tabs, which `sed` can collapse along with the spaces.'
  - '`git mergetool` prints the tools it would try even when there is nothing to merge, but that part goes to standard error.'
  - '`--extcmd` takes a whole command, and `--no-prompt` stops Git asking before it runs.'
checks:
  - name: Two of them, both in a terminal
    run: "cd /home/learner/lab/environments-and-editors/viewers && cat avail.txt"
    expect: "nvimdiff vimdiff"
  - name: And one that needs a window
    run: "cd /home/learner/lab/environments-and-editors/viewers && cat windowed.txt"
    expect: "vscode Use Visual Studio Code (requires a graphical session)"
  - name: What a merge would reach for
    run: "cd /home/learner/lab/environments-and-editors/viewers && cat merge.txt"
    expect: "tortoisemerge emerge vimdiff nvimdiff"
  - name: A diff with no tool at all
    run: "cd /home/learner/lab/environments-and-editors/viewers && cat ext.txt"
    expect: "+oak, two metres, ordered"
setup: |
  GUI_DIR=/home/learner/lab/environments-and-editors/viewers
  @include shared/gui-start.sh
solution: |
  V=/home/learner/lab/environments-and-editors/viewers
  cd $V/gallery
  git difftool --tool-help | sed -n "2,3p" | sed "s/[[:space:]][[:space:]]*/ /g; s/^ //; s/ .*//" | xargs > ../avail.txt
  git difftool --tool-help | grep vscode | sed "s/[[:space:]][[:space:]]*/ /g; s/^ //" > ../windowed.txt
  git mergetool 2>&1 | tail -2 | head -1 > ../merge.txt
  git difftool --no-prompt --extcmd "diff -u --label old --label new" HEAD~1 HEAD | grep "^+o" > ../ext.txt
```

```task
id: gip-no-editor-no-window
title: No window, and no editor either
goal: |
  `~/lab/environments-and-editors/dumb` holds the same lab.

  Find out what Git does when the terminal cannot support an editor, then work around it. Write four files in the lab directory:

  - `dumbstatus.txt`: the exit status of `git var GIT_EDITOR` with `TERM` set to `dumb`;
  - `realeditor.txt`: what the same command answers with `TERM` set to `xterm`;
  - `amend.txt`: the first line Git prints when `git commit --amend` is run with `TERM` set to `dumb`;
  - `fixed.txt`: the subject of the newest commit after you amend it successfully to read `hang the framed one, twice`.
hints:
  - 'Set `TERM` for the one command rather than for the shell, so the rest of your session is unaffected.'
  - 'The exit status is in `$?` immediately after the command, and `echo` can put it in a file.'
  - 'The error goes to standard error, so redirect it before taking the first line.'
  - 'The error message itself tells you which two options let a commit proceed without an editor.'
checks:
  - name: Git refuses rather than guesses
    run: "cd /home/learner/lab/environments-and-editors/dumb && cat dumbstatus.txt"
    expect: "1"
  - name: With a real terminal it answers
    run: "cd /home/learner/lab/environments-and-editors/dumb && cat realeditor.txt"
    expect: "editor"
  - name: The error names both halves
    run: "cd /home/learner/lab/environments-and-editors/dumb && cat amend.txt"
    expect: "error: Terminal is dumb, but EDITOR unset"
  - name: And the message can be supplied instead
    run: "cd /home/learner/lab/environments-and-editors/dumb && cat fixed.txt"
    expect: "hang the framed one, twice"
setup: |
  GUI_DIR=/home/learner/lab/environments-and-editors/dumb
  @include shared/gui-start.sh
solution: |
  D=/home/learner/lab/environments-and-editors/dumb
  cd $D/gallery
  TERM=dumb git var GIT_EDITOR
  echo $? > ../dumbstatus.txt
  TERM=xterm git var GIT_EDITOR > ../realeditor.txt
  TERM=dumb git commit --amend 2>&1 | head -1 > ../amend.txt
  TERM=dumb git commit --amend -m "hang the framed one, twice"
  git log -1 --format="%s" > ../fixed.txt
```

```quiz
id: gip-two-kinds-of-absence
question: "On this machine `git gui` reports that `gui` is not a Git command, while `git instaweb` runs and then complains that lighttpd is not installed. Why do the two failures look so different?"
options:
  - id: a
    text: "`git-gui` is a separate package that was never installed, so Git cannot find a command by that name at all; `git-instaweb` is in Git's exec path and runs, failing only when the web server it drives turns out to be missing"
    correct: true
  - id: b
    text: "`git gui` requires a display and checks for one before starting, while `git instaweb` does not need a display"
  - id: c
    text: "`gui` is an alias that was removed in a recent release, and `instaweb` is still a built-in"
  - id: d
    text: "`git instaweb` falls back to a text mode when no browser is available, and `git gui` has no fallback"
explanation: |
  The difference is where each command lives. Git's graphical pieces come from three places: a separate Tcl/Tk package that provides `gitk`, `git gui` and `git citool`; a script shipped in the exec path, which is what `git instaweb` is; and external diff and merge tools that have nothing to do with Git. When the package is absent, the subcommand does not exist, and Git says so with its usual suggestion list — the manual pages are gone too, which is why `git help gitk` has nothing to show. When the script is present, it runs and fails at the first thing it actually needs, which is a far more useful message because it names what to install.
```

```quiz
id: gip-graph-ordering
question: "`git log --graph --oneline --all` prints the side branch as one unbroken run, but adding `--date-order` interleaves it with the trunk. Which statement is right?"
options:
  - id: a
    text: "`--graph` implies `--topo-order`, which keeps each line of history together; `--date-order` overrides it and sorts by commit time instead"
    correct: true
  - id: b
    text: "`--graph` sorts by commit time by default, and `--date-order` only changes the date that is displayed"
  - id: c
    text: "`--date-order` reverses the output, so the branch appears broken up"
  - id: d
    text: "The two orders differ only when a merge has more than two parents"
explanation: |
  The manual says it plainly under `--graph`: it implies the `--topo-order` option by default, although `--date-order` may also be specified. Topological order answers "what happened on this branch", printing a branch's commits consecutively so the drawing stays readable. Date order answers "what happened that week", which is the right question when you are reconstructing who did what and when, and the wrong one when you are trying to see a branch's shape. Neither reorders history itself; both are views of the same parent links.
```

```quiz
id: gip-partial-stage
question: "After staging one of two hunks in a file with `git add -p`, `git status --short` shows `MM catalog.txt`. What are the two letters?"
options:
  - id: a
    text: "The first is the change between HEAD and the index, the second the change between the index and the working tree — the file is modified on both sides because only part of it was staged"
    correct: true
  - id: b
    text: "The file was modified twice in the same commit range"
  - id: c
    text: "The first letter is the status in the index, the second the status in HEAD, and the repetition means nothing has been committed yet"
  - id: d
    text: "One letter is for the staged hunk and one for each remaining hunk, so a third hunk would add a third letter"
explanation: |
  Short status always prints two columns, the index column first and the working-tree column second, and a partial stage is the clearest case of both being filled. `git diff --cached` shows the first column's content and `git diff` shows the second's; together they are the whole of the change, split where you split it. A fully staged file reads `M ` with a trailing space, and a file changed only in the working tree reads ` M` with a leading one — the position is the information, which is why scripts read fixed columns rather than trimming.
```

```quiz
id: gip-dumb-terminal
question: "A CI job runs `git commit --amend` and fails with `error: Terminal is dumb, but EDITOR unset`. What is the right fix?"
options:
  - id: a
    text: "Pass the message with `-m` or `-F`, so that no editor is needed at all"
    correct: true
  - id: b
    text: "Set `TERM` to a real terminal type so that Git stops considering the terminal dumb"
  - id: c
    text: "Install an editor in the job's image, since Git requires one for any commit"
  - id: d
    text: "Add `--no-edit`, which is the only option that suppresses the editor"
explanation: |
  The error names both halves of the condition and the message itself tells you the way out: supply the message using either the `-m` or the `-F` option. Setting `TERM` would get past the check and then launch a text editor inside a job with no one to type in it, which is worse. `--no-edit` works for an amend that keeps the old message, but it is not the general answer. The diagnostic command is `git var GIT_EDITOR`: with a dumb terminal and nothing configured it exits with status 1 and prints nothing, which is Git refusing to name an editor it could not run.
```
