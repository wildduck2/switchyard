---
id: visual-studio-and-vscode
title: "Visual Studio and VS Code"
summary: "An editor's source-control view is a front end for commands you already know. This lesson takes the four things it offers — stage, unstage, discard and stage selected ranges — and runs each one directly, then opens a conflict and reads it the way the three-way merge editor does: as three blobs in the index, stages one, two and three, which `git show :2:path` will print. It ends by resolving the merge, committing it, and writing the handful of editor settings that change what the front end does."
minutes: 100
objectives:
  - "Name the command behind each button in an editor's source-control view"
  - "Stage part of a file with `git apply --cached` and a trimmed patch, as an editor does for a selected range"
  - "Read the three index stages of a conflicted path with `git ls-files -u` and `git show :<n>:<path>`"
  - "Rewrite a conflicted file in `merge`, `diff3` and `zdiff3` style with `git checkout --conflict`"
  - "Take one whole side of a conflict with `git checkout --ours` and `--theirs`"
  - "Resolve a conflict, verify it with `git diff --cached` and `git ls-files -u`, and commit it"
  - "Explain what `git.path`, `git.autofetch`, `git.mergeEditor` and `git.enableSmartCommit` change"
sources:
  - title: "gitrevisions(7)"
    url: https://git-scm.com/docs/gitrevisions
  - title: "git-checkout(1)"
    url: https://git-scm.com/docs/git-checkout
  - title: "git-apply(1)"
    url: https://git-scm.com/docs/git-apply
resources:
  - title: "git-ls-files(1)"
    url: https://git-scm.com/docs/git-ls-files
    kind: reference
    note: "The `-u` output this lesson reads: mode, object id, stage number and path."
  - title: "git-config(1) merge.conflictStyle"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-mergeconflictStyle
    kind: reference
    note: "The three conflict styles, with the rule that makes zdiff3 differ from diff3."
---

## The editor and the command

```console runnable
$ ls /opt/openvscode-server/bin
helpers
openvscode-server
remote-cli

$ command -v git; git --version
/usr/bin/git
git version 2.53.0

$ cd studio; git log --oneline --all --decorate
59cf3ca (HEAD -> main) a later close
124999f (evening) an evening timetable
dece37d the first plan

$ git status --short
 M list.txt
 M poster.txt
```

The editor in this sandbox is a server build of VS Code, and the important thing about its Git support is how little of it is Git. The extension finds the `git` executable on your machine — the same `/usr/bin/git` the terminal uses — and shells out to it. Every row in the source-control view is a command, every button runs one, and when something goes wrong the output you need is the output of that command.

So the useful way to learn an editor's Git panel is to learn which command each part of it runs. That also transfers: Visual Studio, the JetBrains IDEs and Sublime Merge all drive the same binary, so the mapping below is the same mapping, with different icons on top.

The repository here has two branches that disagree about one file, a tracked file with two separate edits in the working tree, and a third file we are going to throw away.

## Stage, unstage, discard

```console runnable
$ git add poster.txt; git status --short
 M list.txt
M  poster.txt

$ git restore --staged poster.txt; git status --short
 M list.txt
 M poster.txt

$ git restore poster.txt; git status --short
 M list.txt

$ git diff --stat
 list.txt | 4 ++--
 1 file changed, 2 insertions(+), 2 deletions(-)
```

Three buttons, three commands.

The plus beside a changed file is `git add <path>`. Afterwards short status reports `M ` with the letter in the first column — the index column — because the change now lives in the index.

The minus beside a staged file is `git restore --staged <path>`. The letter moves back to the second column. Nothing has been lost; the index entry has simply been reset to what HEAD holds.

The discard arrow is `git restore <path>`, and it is the one button in the panel that destroys work. It overwrites the file in the working tree with the index's copy, which is why `poster.txt` disappears from the status output entirely: the smudged draft is gone and there is no object anywhere that holds it. Editors ask for confirmation before running this one, and that confirmation is the only safety net there is.

[[everyday-git]] covers these as commands; the point here is that there is nothing else underneath.

## A selected range

```console runnable
$ git diff -U1 list.txt > ../all.patch; cat ../all.patch
diff --git a/list.txt b/list.txt
index c9e9e05..6294b16 100644
--- a/list.txt
+++ b/list.txt
@@ -1,3 +1,3 @@
 one
-two
+two, revised
 three
@@ -8,3 +8,3 @@ seven
 eight
-nine
+nine, revised
 ten

$ head -9 ../all.patch > ../one.patch; cat ../one.patch
diff --git a/list.txt b/list.txt
index c9e9e05..6294b16 100644
--- a/list.txt
+++ b/list.txt
@@ -1,3 +1,3 @@
 one
-two
+two, revised
 three

$ git apply --cached ../one.patch; git status --short
MM list.txt

$ git diff --cached
diff --git a/list.txt b/list.txt
index c9e9e05..69b84a8 100644
--- a/list.txt
+++ b/list.txt
@@ -1,5 +1,5 @@
 one
-two
+two, revised
 three
 four
 five

$ git diff
diff --git a/list.txt b/list.txt
index 69b84a8..6294b16 100644
--- a/list.txt
+++ b/list.txt
@@ -6,5 +6,5 @@ five
 six
 seven
 eight
-nine
+nine, revised
 ten

$ git restore --staged list.txt; git status --short
 M list.txt
```

The one source-control feature that looks like magic is staging part of a file — select some lines, choose Stage Selected Ranges, and only those lines move to the index. It is not magic. The editor builds a patch containing just the hunks you chose and pipes it to `git apply --cached`.

You can do it by hand in three steps. Ask for the diff with little context — `-U1` keeps one line either side — and write it to a file. Trim it to the hunks you want; the first hunk of this patch is the first nine lines, four of header and five of hunk. Then `git apply --cached` applies it to the index and leaves the working tree untouched, which is exactly what `--cached` means.

The result is `MM`: the first edit is staged, the second is not, and `git diff --cached` and `git diff` show one each. This is the same state `git add -p` produces, reached a different way, and it is worth knowing both. `git add -p` is better when you are deciding interactively; a patch and `git apply --cached` is better in a script, because it is not interactive at all.

Note the index line in each diff. The staged diff runs from the committed blob to a new blob holding the half-applied file, and the unstaged diff runs from that same new blob to the working tree. The index entry is a real object, not a bookmark.

## A conflict, as the editor sees it

```console runnable
$ git merge evening
Auto-merging show.txt
CONFLICT (content): Merge conflict in show.txt
Automatic merge failed; fix conflicts and then commit the result.

$ git status --short
 M list.txt
UU show.txt

$ git ls-files -u
100644 71417c0b8c66f0ec4737262e16a38bb846e5d490 1	show.txt
100644 a5b0e91913bf9c7ab4e6226189beacd50e35a104 2	show.txt
100644 d48faab604ba5d551fecb81c3d9196734ccd7049 3	show.txt

$ git show :1:show.txt
title: the spring show
opens: ten
closes: five

$ git show :2:show.txt
title: the spring show
opens: ten
closes: seven
staff: two

$ git show :3:show.txt
title: the spring show
opens: ten
closes: nine
staff: two

$ cat show.txt
title: the spring show
opens: ten
<<<<<<< HEAD
closes: seven
=======
closes: nine
>>>>>>> evening
staff: two
```

Now the merge. `git merge evening` fails, which is the normal start of a conflict: `show.txt` is reported as `UU` — unmerged on both sides.

Here is the part worth internalising, because the three-way merge editor is built directly on it. A conflicted path does not have one entry in the index; it has three, and `git ls-files -u` prints them with their stage numbers. Stage 1 is the common ancestor, stage 2 is your side, stage 3 is the side being merged. `gitrevisions(7)` gives you the syntax to read each one: `:1:show.txt`, `:2:show.txt`, `:3:show.txt`.

Print the three and the merge editor's three panes appear. Base says the show closed at five. Ours says it closes at seven and adds a line about staff. Theirs says it closes at nine and adds the same line about staff. One line genuinely disagrees, one line does not disagree at all, and the file in the working tree is Git's attempt to write that down with markers.

[[index-and-tree-plumbing]] goes further into what the index holds; this is the one case where a path has more than one entry in it.

## Three ways to write the same conflict

```console runnable
$ git checkout --conflict=diff3 -- show.txt; cat show.txt
title: the spring show
opens: ten
<<<<<<< ours
closes: seven
staff: two
||||||| base
closes: five
=======
closes: nine
staff: two
>>>>>>> theirs

$ git checkout --conflict=zdiff3 -- show.txt; cat show.txt
title: the spring show
opens: ten
<<<<<<< ours
closes: seven
||||||| base
closes: five
=======
closes: nine
>>>>>>> theirs
staff: two

$ git checkout --ours -- show.txt; cat show.txt
title: the spring show
opens: ten
closes: seven
staff: two

$ git checkout --theirs -- show.txt; cat show.txt
title: the spring show
opens: ten
closes: nine
staff: two

$ git checkout --merge -- show.txt; cat show.txt
title: the spring show
opens: ten
<<<<<<< ours
closes: seven
=======
closes: nine
>>>>>>> theirs
staff: two
```

The working-tree file is a rendering, and `git checkout --conflict` re-renders it from those three stages as many times as you like. Nothing is lost by doing this; the stages stay in the index until the path is resolved.

`diff3` adds the base between the two sides, under a `|||||||` marker. It is the honest view, and it is what lets you answer the only question that matters in a conflict: which side actually changed this line? Here base says five, ours says seven, theirs says nine — both sides moved, so a human has to choose.

`zdiff3` is the same with one improvement. Lines that both sides share at the beginning or the end of the region are pulled out of the conflict, so `staff: two` moves below the final marker where it belongs — both sides added it, it is not in dispute, and there is no reason to make you read it twice. That is the style a merge editor shows you, and it is worth setting as your default.

`--ours` and `--theirs` take one whole side with no markers at all. They are the two buttons at the top of the merge editor — Accept Current and Accept Incoming — and the caution is the same one the editor's wording hides: these take the entire file from that stage, not just the conflicting hunk. If the file had a second, cleanly merged change elsewhere, taking one side would throw it away.

`--merge` puts the default markers back, which is how you undo an exploration.

## Resolving it

```console runnable
$ printf "title: the spring show\nopens: ten\ncloses: nine\nstaff: two\n" > show.txt; cat show.txt
title: the spring show
opens: ten
closes: nine
staff: two

$ git add show.txt; git status --short
 M list.txt
M  show.txt

$ git ls-files -u | wc -l
0

$ git diff --cached --stat
 show.txt | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git commit --no-edit
[main 546876e] Merge branch 'evening'

$ git log --oneline --graph -4
*   546876e Merge branch 'evening'
|\
| * 124999f an evening timetable
* | 59cf3ca a later close
|/
* dece37d the first plan
```

Resolution is writing the file you want and staging it. There is no special command; `git add` on a conflicted path is what tells Git the dispute is settled.

The evidence that it worked is in two places. `git ls-files -u` prints nothing, so no path has stages any more — that is the real test, and it is the one to use in a script. And short status moves `show.txt` to the index column.

`git diff --cached --stat` is worth a look before committing: one line changed. That is the whole of a merge commit's own content here, because everything else came cleanly from one side or the other. A merge commit's diff is only the conflict resolution, which is why a reviewer can read even a large merge quickly if they know to ask for it.

`git commit --no-edit` takes the message Git prepared, which matters in a terminal with no editor, and the graph shows what you expect: a merge commit with both branches beneath it.

[[merge-engine]] is where the resolution strategies live; this lesson is only about the surface an editor puts on them.

## The settings that change the front end

```console runnable
$ mkdir -p .vscode

$ printf "{\n  \"git.path\": \"/usr/bin/git\",\n  \"git.autofetch\": false,\n  \"git.mergeEditor\": true,\n  \"git.enableSmartCommit\": false\n}\n" > .vscode/settings.json; cat .vscode/settings.json
{
  "git.path": "/usr/bin/git",
  "git.autofetch": false,
  "git.mergeEditor": true,
  "git.enableSmartCommit": false
}

$ git status --short
 M list.txt
?? .vscode/

$ rm -rf .vscode ../all.patch ../one.patch; git status --short
 M list.txt
```

A handful of settings change what the editor does with Git, and they live in a JSON file the editor reads — `.vscode/settings.json` inside the project, or your own user settings outside it.

`git.path` tells the extension which `git` executable to use. Set it when you have more than one installed, or when Git is somewhere unusual; it is the first thing to check when the panel says Git is not found.

`git.autofetch` makes the editor run `git fetch` periodically in the background. It is convenient and it is network traffic on a timer, which is worth knowing about on a metered connection or against a server that counts requests.

`git.mergeEditor` chooses between the three-pane merge editor and plain text with markers. Both edit the same file; the editor just hides the markers behind panes.

`git.enableSmartCommit` makes a commit with nothing staged commit all changes instead. It saves a keystroke and it is how people accidentally commit files they had not looked at, which is why it is off here.

Note what the file does to the repository: it is untracked, and short status reports `.vscode/` as a directory rather than listing the file inside it, which is what Git does for any untracked directory until you ask for more detail. Whether that directory belongs in the repository is a team decision — shared settings are useful, personal ones are noise.

## What the manual says

```console runnable
$ MANWIDTH=78 git help checkout 2>/dev/null | col -bx | sed -n "/^       --conflict=<style>$/,+5p"
       --conflict=<style>
           The same as --merge option above, but changes the way the
           conflicting hunks are presented, overriding the
           merge.conflictStyle configuration variable. Possible values are
           merge (default), diff3, and zdiff3.


$ MANWIDTH=78 git help config 2>/dev/null | col -bx | sed -n "/^       merge.conflictStyle$/,+14p"
       merge.conflictStyle
           Specify the style in which conflicted hunks are written out to
           working tree files upon merge. The default is "merge", which shows
           a <<<<<<< conflict marker, changes made by one side, a =======
           marker, changes made by the other side, and then a >>>>>>> marker.
           An alternate style, "diff3", adds a ||||||| marker and the
           original text before the ======= marker. The "merge" style tends
           to produce smaller conflict regions than diff3, both because of
           the exclusion of the original text, and because when a subset of
           lines match on the two sides, they are just pulled out of the
           conflict region. Another alternate style, "zdiff3", is similar to
           diff3 but removes matching lines on the two sides from the
           conflict region when those matching lines appear near either the
           beginning or end of a conflict region.


$ MANWIDTH=78 git help ls-files 2>/dev/null | col -bx | sed -n "/^       -u, --unmerged$/,+3p"
       -u, --unmerged
           Show information about unmerged files in the output, but do not
           show any other tracked files (forces --stage, overrides --cached).


$ MANWIDTH=78 git help revisions 2>/dev/null | col -bx | grep -A 8 -F ":[<n>:]<path>"
       :[<n>:]<path>, e.g. :0:README, :README
           A colon, optionally followed by a stage number (0 to 3) and a
           colon, followed by a path, names a blob object in the index at the
           given path. A missing stage number (and the colon that follows it)
           names a stage 0 entry. During a merge, stage 1 is the common
           ancestor, stage 2 is the target branch's version (typically the
           current branch), and stage 3 is the version from the branch which
           is being merged.


$ MANWIDTH=78 git help apply 2>/dev/null | col -bx | sed -n "/^       --cached$/,+3p"
       --cached
           Apply the patch to just the index, without touching the working
           tree. If --check is in effect, merely check that it would apply
           cleanly to the index entry.
```

Five passages.

`git-checkout(1)` on `--conflict=<style>`: it is the same as `--merge` but changes how the conflicting hunks are presented, overriding `merge.conflictStyle`, with `merge`, `diff3` and `zdiff3` as the possible values.

`git-config(1)` on `merge.conflictStyle`, which describes all three and gives the rule that separates the last two: `zdiff3` removes matching lines on the two sides from the conflict region when those matching lines appear near either the beginning or the end of it. That sentence is exactly what you watched happen to the staff line.

`git-ls-files(1)` on `-u`: show information about unmerged files and nothing else, forcing `--stage`.

`gitrevisions(7)` on `:<n>:<path>`, which is the authoritative statement of the stage numbering — a missing stage number names a stage 0 entry, and during a merge stage 1 is the common ancestor, stage 2 is the target branch's version, and stage 3 is the version from the branch being merged.

And `git-apply(1)` on `--cached`: apply the patch to just the index, without touching the working tree.

The next lesson takes the same mapping to the other editors people arrive with — the JetBrains IDEs and Sublime Text — and to the operations their panels name differently.

```task
id: vsc-stage-a-range
title: Stage a selected range by hand
goal: |
  `~/lab/environments-and-editors/ranges` holds `studio`, with two separate edits to `list.txt` in the working tree.

  Do what Stage Selected Ranges does: build a patch of the first edit only and apply it to the index. Write four files in the lab directory, not in the repository:

  - `hunks.txt`: how many hunks the whole diff of `list.txt` has at one line of context;
  - `short.txt`: the short status line for `list.txt` once the first edit alone is staged;
  - `staged.txt`: the added line of the staged diff, with its leading plus;
  - `unstaged.txt`: the added line of the diff that is still unstaged, with its leading plus.
hints:
  - 'A hunk begins with a line starting with two at signs.'
  - 'At one line of context the first hunk takes the first nine lines of the patch, four of header and five of hunk.'
  - '`git apply` has an option that applies a patch to the index and leaves the working tree alone.'
  - 'Write the patch files outside the repository, or they will appear in the status output.'
checks:
  - name: Two separate edits
    run: "cd /home/learner/lab/environments-and-editors/ranges && cat hunks.txt"
    expect: "2"
  - name: One staged, one not
    run: "cd /home/learner/lab/environments-and-editors/ranges && cat short.txt"
    expect: "MM list.txt"
  - name: The half that moved
    run: "cd /home/learner/lab/environments-and-editors/ranges && cat staged.txt"
    expect: "+two, revised"
  - name: The half that stayed
    run: "cd /home/learner/lab/environments-and-editors/ranges && cat unstaged.txt"
    expect: "+nine, revised"
setup: |
  STUDIO_DIR=/home/learner/lab/environments-and-editors/ranges
  @include shared/studio-start.sh
solution: |
  R=/home/learner/lab/environments-and-editors/ranges
  cd $R/studio
  git diff -U1 list.txt > $R/all.patch
  grep "^@@" $R/all.patch | wc -l > $R/hunks.txt
  head -9 $R/all.patch > $R/one.patch
  git apply --cached $R/one.patch
  git status --short list.txt > $R/short.txt
  git diff --cached | grep "^+t" > $R/staged.txt
  git diff | grep "^+n" > $R/unstaged.txt
```

```task
id: vsc-read-the-stages
title: Read the merge editor's three panes
goal: |
  `~/lab/environments-and-editors/stages` holds the same lab. The `evening` branch disagrees with `main` about `show.txt`.

  Start the merge, let it conflict, and read the three index entries the merge editor would show you. Write four files in the lab directory:

  - `count.txt`: how many unmerged index entries the repository has;
  - `base.txt`: the `closes` line of the common ancestor's version;
  - `ours.txt`: the `closes` line of your side's version;
  - `theirs.txt`: the `closes` line of the version being merged.
hints:
  - 'The merge will fail, and that is the point; carry on afterwards.'
  - '`git ls-files -u` lists one row per stage, so a conflicted path contributes three.'
  - 'A blob in the index is named with a colon, a stage number, another colon and the path.'
  - 'Stage 1 is the ancestor, stage 2 is your side, stage 3 is theirs.'
checks:
  - name: Three entries for one path
    run: "cd /home/learner/lab/environments-and-editors/stages && cat count.txt"
    expect: "3"
  - name: What it used to say
    run: "cd /home/learner/lab/environments-and-editors/stages && cat base.txt"
    expect: "closes: five"
  - name: What you made it say
    run: "cd /home/learner/lab/environments-and-editors/stages && cat ours.txt"
    expect: "closes: seven"
  - name: What they made it say
    run: "cd /home/learner/lab/environments-and-editors/stages && cat theirs.txt"
    expect: "closes: nine"
setup: |
  STUDIO_DIR=/home/learner/lab/environments-and-editors/stages
  @include shared/studio-start.sh
solution: |
  S=/home/learner/lab/environments-and-editors/stages
  cd $S/studio
  git merge evening
  git ls-files -u | wc -l > $S/count.txt
  git show :1:show.txt | grep closes > $S/base.txt
  git show :2:show.txt | grep closes > $S/ours.txt
  git show :3:show.txt | grep closes > $S/theirs.txt
```

```task
id: vsc-three-renderings
title: Render one conflict three ways
goal: |
  `~/lab/environments-and-editors/styles` holds the same lab.

  Start the merge and then rewrite the conflicted file in each of the three conflict styles, plus one whole side. Write four files in the lab directory:

  - `plain.txt`: how many lines `show.txt` has in the default style;
  - `base.txt`: the line immediately after the `|||||||` marker in `diff3` style;
  - `hoisted.txt`: the last line of the file in `zdiff3` style;
  - `theirs.txt`: the `closes` line after taking the incoming side whole.
hints:
  - 'The file in the working tree is a rendering; `git checkout --conflict` writes it again from the index.'
  - 'The marker line is seven pipe characters, and `grep -A 1` will print the line after a match.'
  - 'In `zdiff3` the lines both sides agree on move out of the conflict, which changes which line is last.'
  - 'Taking one side whole is a different option from choosing a style.'
checks:
  - name: Markers and both sides
    run: "cd /home/learner/lab/environments-and-editors/styles && cat plain.txt"
    expect: "8"
  - name: The ancestor, shown
    run: "cd /home/learner/lab/environments-and-editors/styles && cat base.txt"
    expect: "closes: five"
  - name: The line nobody disputes
    run: "cd /home/learner/lab/environments-and-editors/styles && cat hoisted.txt"
    expect: "staff: two"
  - name: Accept incoming
    run: "cd /home/learner/lab/environments-and-editors/styles && cat theirs.txt"
    expect: "closes: nine"
setup: |
  STUDIO_DIR=/home/learner/lab/environments-and-editors/styles
  @include shared/studio-start.sh
solution: |
  Y=/home/learner/lab/environments-and-editors/styles
  cd $Y/studio
  git merge evening
  wc -l < show.txt > $Y/plain.txt
  git checkout --conflict=diff3 -- show.txt
  grep -A 1 "^|||||||" show.txt | tail -1 > $Y/base.txt
  git checkout --conflict=zdiff3 -- show.txt
  tail -1 show.txt > $Y/hoisted.txt
  git checkout --theirs -- show.txt
  grep closes show.txt > $Y/theirs.txt
```

```task
id: vsc-settle-the-merge
title: Settle the merge and prove it
goal: |
  `~/lab/environments-and-editors/settle` holds the same lab.

  Start the merge, resolve `show.txt` so that it opens at ten, closes at nine and keeps the staff line, and commit the result with the message Git prepared. Write four files in the lab directory:

  - `cached.txt`: the name of the file the merge commit will carry a change to, taken from the staged diff before you commit;
  - `unmerged.txt`: how many unmerged index entries are left once the path is staged;
  - `subject.txt`: the subject of the commit you made;
  - `parents.txt`: how many parents that commit has.
hints:
  - 'Resolving is just writing the file you want and staging it; there is no separate resolve command.'
  - '`git diff --cached --name-only` names the staged paths without printing the diff.'
  - 'The prepared message is used by the option that commits without opening an editor.'
  - 'The parents are the `%p` placeholder, and `wc -w` counts them.'
checks:
  - name: The merge carries one file
    run: "cd /home/learner/lab/environments-and-editors/settle && cat cached.txt"
    expect: "show.txt"
  - name: Nothing is unmerged any more
    run: "cd /home/learner/lab/environments-and-editors/settle && cat unmerged.txt"
    expect: "0"
  - name: The message Git prepared
    run: "cd /home/learner/lab/environments-and-editors/settle && cat subject.txt"
    expect: "Merge branch 'evening'"
  - name: Two parents, as a merge should have
    run: "cd /home/learner/lab/environments-and-editors/settle && cat parents.txt"
    expect: "2"
setup: |
  STUDIO_DIR=/home/learner/lab/environments-and-editors/settle
  @include shared/studio-start.sh
solution: |
  T=/home/learner/lab/environments-and-editors/settle
  cd $T/studio
  git merge evening
  printf 'title: the spring show\nopens: ten\ncloses: nine\nstaff: two\n' > show.txt
  git add show.txt
  git diff --cached --name-only > $T/cached.txt
  git ls-files -u | wc -l > $T/unmerged.txt
  git commit --no-edit
  git log -1 --format="%s" > $T/subject.txt
  git log -1 --format="%p" | wc -w > $T/parents.txt
```

```quiz
id: vsc-what-stage-ranges-runs
question: "You select four lines in an editor and choose Stage Selected Ranges. Which command does that correspond to?"
options:
  - id: a
    text: "`git apply --cached` with a patch the editor built containing only the hunks you selected"
    correct: true
  - id: b
    text: "`git add --patch` with the answers filled in from your selection"
  - id: c
    text: "`git add` on a temporary copy of the file that contains only the selected lines"
  - id: d
    text: "`git update-index --cacheinfo` with a blob built from the selected lines"
explanation: |
  The editor has the diff already, so it trims it to the hunks you chose and applies that patch to the index. `--cached` is the option that makes `git apply` touch the index and leave the working tree alone, which is exactly the half of the operation a partial stage wants. You can do the same by hand: `git diff -U1 <path>` into a file, cut it down to the hunks you want, then `git apply --cached`. The result is a file with changes on both sides — `MM` in short status — which is the same state `git add -p` produces by a different route.
```

```quiz
id: vsc-stage-numbers
question: "During a conflicted merge, `git show :3:show.txt` prints a version of the file. Which one?"
options:
  - id: a
    text: "The version from the branch being merged in — stage 3 is theirs, stage 2 is yours and stage 1 is the common ancestor"
    correct: true
  - id: b
    text: "The third conflicting hunk of the file"
  - id: c
    text: "The version three commits back on the current branch"
  - id: d
    text: "The merged result Git produced before it gave up"
explanation: |
  A conflicted path has three index entries instead of one, and `gitrevisions(7)` fixes the numbering: a missing stage number names a stage 0 entry, and during a merge stage 1 is the common ancestor, stage 2 is the target branch's version — typically the branch you are on — and stage 3 is the version from the branch being merged. `git ls-files -u` lists them with their object ids. Those three blobs are the three panes of a merge editor, and reading them is the fastest way to answer the question that actually decides a conflict: which side changed this line, and which side left it alone?
```

```quiz
id: vsc-zdiff3-rule
question: "A conflict region ends with the same line on both sides. What does `zdiff3` do that `diff3` does not?"
options:
  - id: a
    text: "It moves that shared line out of the conflict region, below the closing marker, so only the genuinely differing lines stay between the markers"
    correct: true
  - id: b
    text: "It omits the common ancestor section, making the region smaller"
  - id: c
    text: "It sorts the two sides so that matching lines line up visually"
  - id: d
    text: "It marks the shared line with a fourth marker so you can see it was common"
explanation: |
  The manual's wording is precise: `zdiff3` is similar to `diff3` but removes matching lines on the two sides from the conflict region when those matching lines appear near either the beginning or the end of that region. Both sides still get their markers and the ancestor is still shown under `|||||||`; what leaves is the text nobody disagreed about. The result is a smaller region that contains only a real decision, which is why it is the style worth setting as your default and the style a three-pane merge editor is effectively showing you.
```

```quiz
id: vsc-accept-current-scope
question: "A conflicted file has one conflicting hunk and one change elsewhere that merged cleanly. You press Accept Current Change, which runs `git checkout --ours -- <path>`. What do you get?"
options:
  - id: a
    text: "The whole file as your side had it, which throws away the cleanly merged change from the other side"
    correct: true
  - id: b
    text: "Your side of the conflicting hunk, with the cleanly merged change kept"
  - id: c
    text: "An error, because the path has unmerged entries"
  - id: d
    text: "Your side of every hunk, staged and ready to commit"
explanation: |
  `--ours` and `--theirs` work on the path, not on the hunk: they write out stage 2 or stage 3 of the index in full. Stage 2 is your branch's version of the whole file as it stood before the merge, so anything the other side contributed — including changes Git had already merged without complaint — is gone. Nothing is staged either; the path still has its three stages until you `git add` it. When a file has one conflict among several changes, edit the markers instead, or re-render with `git checkout --conflict=zdiff3` and resolve the one region by hand.
```
