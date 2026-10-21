---
id: linting-and-formatting
title: "Linting and formatting"
summary: "One script with four problems, and one entry point that finds them: a formatter that decides what a machine can decide, a linter with five tagged rules, and `actionlint` over the workflow files. The same entry point then runs in three places — the lint job, a `pre-commit` hook that reads the index through `git write-tree`, and a bare repository's `pre-receive` hook that reads the commit arriving — which is where the differences between those three places become visible: a commit refused while the working tree is clean, a commit accepted while the working tree is dirty, `--no-verify` walking past the client hook, and a server that is not the committer's to switch off. It ends with a case table that proves the linter's rules still fire."
minutes: 115
objectives:
  - "Read a formatter's check mode and a linter's tagged findings, and say which problems belong to which tool"
  - "Write one entry point that runs both plus `actionlint` and prints a single greppable summary line"
  - "Run that entry point as a job, supplying the repository with `--bind` and the missing tool with a read-only mount"
  - "Install a `pre-commit` hook that checks the index through `git write-tree` and `git archive`, without reading the working tree"
  - "Explain a refused commit whose working tree is clean, and an accepted commit whose working tree is not"
  - "Say what `--no-verify` reaches and what it does not, and why that is where the boundary is"
  - "Read a server-side refusal that quotes the same findings, and the push output that carries it"
  - "Keep a case table that proves each lint rule still fires, and read a disagreement when one stops"
sources:
  - title: "githooks: pre-commit"
    url: https://git-scm.com/docs/githooks#_pre_commit
  - title: "git write-tree"
    url: https://git-scm.com/docs/git-write-tree
  - title: "git archive"
    url: https://git-scm.com/docs/git-archive
  - title: "actionlint"
    url: https://github.com/rhysd/actionlint
resources:
  - title: "actionlint checks"
    url: https://github.com/rhysd/actionlint/blob/main/docs/checks.md
    kind: docs
    note: "What the third tool in the entry point actually knows about a workflow file, rule by rule."
  - title: "ShellCheck"
    url: https://www.shellcheck.net/
    kind: docs
    note: "The real linter the lab's five rules stand in for, and the source of the three it catches here."
  - title: "git commit"
    url: https://git-scm.com/docs/git-commit
    kind: docs
    note: "Where the bypass flag is defined, and the list of hooks it skips."
---

## Two tools, and a script with four problems

```console runnable
$ sed -n l src/backup.sh
#!/bin/sh$
# Copies the release marker somewhere safe.$
dir=${1:-releases}$
if [ -f "$dir/current" ]; then   $
    cp "$dir/current" /tmp/backup.marker$
    echo -e "backup: kept\\t$dir/current"$
else$
    echo "backup: nothing to keep"$
fi$

$ sh tools/fmt.sh --check src/deploy.sh src/backup.sh; echo "formatter exit status $?"
would reformat src/backup.sh
formatter exit status 1

$ sh tools/lint.sh src/deploy.sh src/backup.sh; echo "linter exit status $?"
lints: src/backup.sh:1: nothing sets the unset-variable option [nosetu]
lints: src/backup.sh:5: a fixed path under the temporary directory, use mktemp [tmpfile]
lints: src/backup.sh:6: echo with an option is not portable, use printf [echoe]
linter exit status 1
```

`src/backup.sh` is nine lines and four of them are a problem. Reading it with `sed -n l` rather than `cat` is worth the habit: `l` prints each line unambiguously, marking the end of the line with a dollar sign so that trailing whitespace is visible, and doubling a backslash so that a backslash in the file is not mistaken for an escape the terminal performed. Line four ends with three spaces before its dollar sign. Lines five, six and eight begin with four spaces. Line six contains a real backslash followed by a `t`, shown as a doubled backslash, inside an `echo -e`.

The formatter has three rules and no opinions beyond them: no trailing whitespace, indentation with tabs, and one newline at the end of the file. In `--check` mode it does not touch anything; it prints `would reformat` and the name of each file it would change, and exits non-zero if there was one. That is the convention the real formatters use — `gofmt -l`, `black --check`, `prettier --check` — and it exists so that a pipeline can ask the question without the answer being a modified checkout.

The linter reports lines rather than files, because its findings are not mechanical. Three of its five rules fire here. Nothing sets the unset-variable option, reported against line 1 because the finding is about the file and the top of the file is where the fix goes. There is a fixed path under the temporary directory on line 5, which is the bug that makes two copies of a script running at once destroy each other's work. And `echo -e` on line 6 is not portable: the option is a bashism, and `/bin/sh` on another machine will print the letters `-e` and the backslash-t as they stand. Each message ends with a tag in square brackets, which will matter twice later.

Note what neither tool says about `src/deploy.sh`. A tool that says nothing about a file it has read is doing its job; a tool that always has something to say trains people to stop reading its output.

## One entry point

```console runnable
$ cat tools/checks.sh
#!/bin/sh
# One entry point, run in three places: by the workflow, by the commit hook
# and by the server. Everything it needs is in the tree it is standing in.
set -u
cd "$(dirname "$0")/.." || exit 2
files=$(find src tests tools -name '*.sh' | sort; find hooks -type f | sort)
out=$(mktemp -d)
sh tools/fmt.sh --check $files > "$out/fmt" 2>&1
sh tools/lint.sh $files > "$out/lint" 2>&1
actionlint .github/workflows/*.yml > "$out/al" 2>&1
nf=$(grep -c '^would reformat ' "$out/fmt" || true)
nl=$(grep -c '^lints: ' "$out/lint" || true)
na=$(grep -c '^\.github/' "$out/al" || true)
cat "$out/fmt" "$out/lint" "$out/al"
echo "checks: $nf unformatted, $nl problems, $na workflow errors"
rm -rf "${out:?}"
[ "$nf" -eq 0 ] && [ "$nl" -eq 0 ] && [ "$na" -eq 0 ]

$ sh tools/checks.sh; echo "checks exit status $?"
would reformat src/backup.sh
lints: src/backup.sh:1: nothing sets the unset-variable option [nosetu]
lints: src/backup.sh:5: a fixed path under the temporary directory, use mktemp [tmpfile]
lints: src/backup.sh:6: echo with an option is not portable, use printf [echoe]
checks: 1 unformatted, 3 problems, 0 workflow errors
checks exit status 1
```

Three tools, one script, one line of summary. It is worth reading in full because every later section runs this exact file and nothing else.

The first line of work is `cd "$(dirname "$0")/.."`, which moves to the repository root no matter where the script was invoked from — a hook runs from the top of the working tree, a job runs from the workspace, and a person runs it from wherever they happen to be standing. The file list is two `find` commands in one command substitution: everything named with a shell extension under `src`, `tests` and `tools`, and then every file under `hooks`, because a hook has no extension and would be missed by the first pattern. Each is sorted, so the output is in the same order every time; unsorted output turns a diff between two runs into a puzzle.

Then a scratch directory from `mktemp -d`, and the three tools each into their own file inside it. Keeping the output rather than letting it stream has one purpose: the counts. `grep -c` over the formatter's output counts the lines beginning `would reformat`, over the linter's output the lines beginning `lints: `, and over `actionlint`'s the lines beginning `.github/`, which is how `actionlint` starts every finding — file, line, column, message. The `|| true` on each is belt and braces, because `grep -c` exits 1 when it counts nothing, and a script that later grows a `set -e` would otherwise fall over on a clean tree.

The three files are then printed in a fixed order, the summary line reports the three numbers, and the exit status is the conjunction of all three being zero. On this tree that is one unformatted file, three problems, no workflow errors, and exit status 1.

That summary line is the contract. Two of the three readers of this script are hooks that need to say something short to a person, and a single greppable line beginning with a known word is what makes that possible without parsing anything.

## The job that runs it, and what it has to see

```console runnable
$ act --list -W .github/workflows/ci.yml 2>/dev/null
Stage  Job ID  Job name  Workflow name  Workflow file  Events           
0      lint    lint      ci             ci.yml         push,pull_request
0      test    test      ci             ci.yml         push,pull_request

$ act push -W .github/workflows/ci.yml --job lint -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --container-options "-v /usr/local/bin/actionlint:/usr/local/bin/actionlint:ro" > ../lint.log 2>&1; echo "run exit status $?"
run exit status 1

$ grep -E "^\[[^]]+\] +(⭐|✅|❌|\| )" ../lint.log | tail -9
[ci/lint] ⭐ Run Main the project's own checks
[ci/lint]   | would reformat src/backup.sh
[ci/lint]   | lints: src/backup.sh:1: nothing sets the unset-variable option [nosetu]
[ci/lint]   | lints: src/backup.sh:5: a fixed path under the temporary directory, use mktemp [tmpfile]
[ci/lint]   | lints: src/backup.sh:6: echo with an option is not portable, use printf [echoe]
[ci/lint]   | checks: 1 unformatted, 3 problems, 0 workflow errors
[ci/lint]   ❌  Failure - Main the project's own checks [54.694459ms]
[ci/lint] ⭐ Run Complete job
[ci/lint]   ✅  Success - Complete job

$ act push -W .github/workflows/ci.yml --job test -P ubuntu-latest=ubuntu:24.04 --pull=false --bind > ../test.log 2>&1; echo "run exit status $?"
run exit status 0

$ grep -E "^\[[^]]+\] +\| " ../test.log
[ci/test]   | suite: the marker case passed
[ci/test]   | suite: all cases passed
```

`act --list` reads the workflow and prints its jobs: `lint` and `test`, both in stage 0, because neither waits for the other. Stages are act's rendering of `needs`; two jobs with no dependencies between them are the same stage and run together. The rows carry trailing spaces, which is the column padding, and the informational line act writes about its plan goes to standard error, which is why it is redirected away here.

`--job lint` runs one of them, and the rest of that command line is this sandbox's substitute for a hosted runner. There is no network and no `actions/checkout`, so the repository has to arrive some other way: `--bind` gives the job the working directory as it stands, at its own path. The image is named explicitly because the default executor on this machine has the tools but an empty workspace, and `--pull=false` keeps act from trying to fetch an image that is already local. That leaves one gap — `ubuntu:24.04` has a shell, `sed`, `grep` and `awk`, but it has never heard of `actionlint` — and `--container-options` closes it by lending the machine's own binary to the container, read-only, at the path the script will look for.

The result is the point of the exercise: the job prints the same five lines a person gets in the terminal, in the same order, and fails. The step is logged by name, because it has a `name:` in the workflow — a step without one is logged with its whole script, which is worth avoiding for anything longer than a line. The timing in brackets is the step's duration. After the failed step act still runs the job's own teardown, which succeeds, so the last two lines are a success inside a run whose exit status is 1. Reading only the last line of act's output is how people conclude that a failing pipeline passed.

The second job is the suite from the previous lesson, which passes, and its two lines are all it prints. One workflow, two jobs: one of them is the gate on how the code is written, the other is the gate on what it does.

## Fixing the four problems

```console runnable
$ sh tools/fmt.sh --write src/backup.sh
reformatted src/backup.sh

$ git diff --stat
 src/backup.sh | 8 ++++----
 1 file changed, 4 insertions(+), 4 deletions(-)

$ sed -n l src/backup.sh | sed -n "4,6p"
if [ -f "$dir/current" ]; then$
\tcp "$dir/current" /tmp/backup.marker$
\techo -e "backup: kept\\t$dir/current"$

$ sed -i '/^# Copies/a set -u' src/backup.sh

$ sed -i '/^dir=/a keep=$(mktemp -d)' src/backup.sh

$ sed -i "s|/tmp/backup.marker|\"\$keep/backup.marker\"|" src/backup.sh

$ sed -i "s|echo -e .*|printf \"backup: kept %s\\\\n\" \"\$dir/current\"|" src/backup.sh

$ cat src/backup.sh
#!/bin/sh
# Copies the release marker somewhere safe.
set -u
dir=${1:-releases}
keep=$(mktemp -d)
if [ -f "$dir/current" ]; then
	cp "$dir/current" "$keep/backup.marker"
	printf "backup: kept %s\n" "$dir/current"
else
	echo "backup: nothing to keep"
fi

$ sh tools/checks.sh; echo "checks exit status $?"
checks: 0 unformatted, 0 problems, 0 workflow errors
checks exit status 0
```

The formatter in `--write` mode rewrites what it can decide and says what it rewrote, and exits zero: it has not found a problem, it has removed one. `git diff --stat` puts a number on what it touched — four lines changed, which are the three indented lines and the one with trailing whitespace. Reading those lines again with `sed -n l` shows tabs where four spaces were, and the doubled backslash still sitting in the `echo -e`, because the formatter has no opinion about what a line says.

The three remaining problems are the ones a machine should not fix on its own, and each is fixed here with the smallest edit that answers the finding. `set -u` is inserted after the comment, so an unset variable is an error rather than an empty string. A scratch directory from `mktemp -d` is created and the fixed path under the temporary directory becomes a path inside it, so two runs cannot collide. And the `echo -e` becomes a `printf` with a format string, which is the portable way to ask for a tab: `printf` interprets the escape in the format, every shell's `printf` agrees about it, and the value is passed as an argument rather than being part of the format, so a filename containing a percent sign cannot change the meaning of the line.

The script is then nine lines that say what the old one said, and the entry point agrees: zero, zero, zero, exit status 0. The division of labour is the part to carry away. The formatter decided what no human needs to discuss. The linter raised three things a human had to decide, and said what each one was and where. Neither tool fixed the other's findings.

## The same checks, before the commit exists

```console runnable
$ cp hooks/pre-commit .git/hooks/pre-commit; chmod +x .git/hooks/pre-commit; ls -l .git/hooks/pre-commit | awk "{print \$1, \$NF}"
-rwxr-xr-x .git/hooks/pre-commit

$ git add -A; git commit -m "fix the backup script" > ../c1.log 2>&1; echo "commit exit status $?"
commit exit status 0

$ cat ../c1.log
pre-commit: 0 unformatted, 0 problems, 0 workflow errors
[main 77a0847] fix the backup script
 1 file changed, 6 insertions(+), 4 deletions(-)

$ sed -i "s|printf \"backup: kept|echo -e \"backup: kept|" src/backup.sh

$ git add -A; git commit -m "a commit that should not happen" > ../c2.log 2>&1; echo "commit exit status $?"
commit exit status 1

$ cat ../c2.log
pre-commit: src/backup.sh:8: echo with an option is not portable, use printf [echoe]
pre-commit: 0 unformatted, 1 problems, 0 workflow errors
pre-commit: refusing; run sh tools/fmt.sh --write on the files named and fix the rest
```

A hook is a file in `.git/hooks` with the name of the event and the executable bit set; without that bit git ignores it silently, which is the most common reason a hook "does not work". `.git/hooks` is not version controlled, so the repository keeps its copy under `hooks/` and it is installed by copying — one line here, and in a real project the line the setup instructions carry, or `core.hooksPath` pointed at the versioned directory. Which hooks exist, how they are installed for a whole team, and what each one is handed is [[hooks-and-policy]]'s subject.

The hook is seven lines of work. `git write-tree` takes the index — the staged content, exactly what a commit would record — and writes it out as a tree object, printing the object's name. `git archive` turns that tree back into a tar stream, which is extracted into a scratch directory. Then `checks.sh` runs there, on a copy of the proposed commit, and its summary line is relabelled with the hook's name so the person committing can see who is talking. Nothing in that sequence reads the working tree, and nothing in it writes to the working tree; the index and the tree objects are [[index-and-tree-plumbing]]'s territory, and this is the use that justifies learning them.

The first commit shows the agreeable case: one line from the hook, then git's own report of the commit it made. The shas in these outputs are computed from content, author and time, so yours will differ throughout this lesson.

Then the `echo -e` is put back, staged, and committed again. The hook prints the finding, prints the summary, and prints what to do about it — a refusal that quotes the rule it is applying and names the command that fixes the mechanical half. The commit exits 1 and no commit was made. That last part is worth stating plainly: a `pre-commit` hook that exits non-zero stops the commit from existing at all, which is why it is the right place for this check and the wrong place for anything slow.

## What the hook reads

```console runnable
$ git restore --source=HEAD --worktree src/backup.sh; git status --short
MM src/backup.sh

$ git commit -m "the worktree is fine now" > ../c3.log 2>&1; echo "commit exit status $?"
commit exit status 1

$ grep -E "^pre-commit: (lints: |refusing)" ../c3.log
pre-commit: refusing; run sh tools/fmt.sh --write on the files named and fix the rest

$ git add -A; git status --short | wc -l
0

$ printf '%s\n' '# A comment the suite does not mind.' >> src/deploy.sh; git add src/deploy.sh

$ sed -i "s|printf \"backup: kept|echo -e \"backup: kept|" src/backup.sh

$ git status --short
 M src/backup.sh
M  src/deploy.sh

$ git commit -m "a comment, and a mess left on the desk" > ../c4.log 2>&1; echo "commit exit status $?"
commit exit status 0

$ cat ../c4.log
pre-commit: 0 unformatted, 0 problems, 0 workflow errors
[main b369c6e] a comment, and a mess left on the desk
 1 file changed, 1 insertion(+)

$ sh tools/checks.sh > ../ck1.log 2>&1; echo "checks exit status $?"
checks exit status 1

$ tail -2 ../ck1.log
lints: src/backup.sh:8: echo with an option is not portable, use printf [echoe]
checks: 0 unformatted, 1 problems, 0 workflow errors
```

This is the experiment that pins down what the hook's subject is. `git restore --source=HEAD --worktree src/backup.sh` writes the file's content as HEAD has it into the working tree and leaves the index alone, so the file on disk is good again while the broken version is still staged. `git status --short` prints `MM`: the first column is the index against HEAD, the second is the working tree against the index, and both differ. The commit is still refused, and the refusal is unchanged — the working tree is clean, and the hook never looked at it.

The inverse case needs a little arranging. Staging everything makes the index equal HEAD again, and `git status --short` then prints nothing at all, so there would be nothing to commit. So a genuine change is staged — a comment appended to `src/deploy.sh` — and the bad line is put back in the working tree only. Now status shows two files in two different states: a space then `M` for the file changed only on disk, and `M` then a space for the file changed only in the index. The commit succeeds, the hook reporting zero problems, and git records one file changed: the comment.

Both of those are correct, and the second one surprises people. Running the entry point by hand immediately afterwards fails, with one problem in the file that is still broken on disk. So the commit is clean and the working tree is not, at the same moment, and neither statement is wrong. A `pre-commit` hook's subject is the commit, which is the right subject — it is what will be pushed, merged and read by everybody else — but it means a hook that passed is not a promise about the desk you are standing at. What a person runs by hand is about the files; what the hook runs is about the commit.

## The hook the committer can switch off

```console runnable
$ git add -A; git status --short | wc -l
1

$ git commit --no-verify -m "slip past the hook" > ../c5.log 2>&1; echo "commit exit status $?"
commit exit status 0

$ cat ../c5.log
[main 1e9aae6] slip past the hook
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git show --oneline --stat HEAD | head -4
1e9aae6 slip past the hook
 src/backup.sh | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)
```

`git commit --no-verify` skips the `pre-commit` and `commit-msg` hooks. There is no output from the hook, because the hook did not run, and the commit is made; `git show` confirms the broken line is in history now.

That is not a hole to be plugged. The hook is a file inside a clone that belongs to the person committing: they can pass the flag, delete the file, remove its executable bit, or edit the rule out. Every one of those is a single command, and none of them needs permission from anybody. A client-side hook is therefore a convenience for the person committing — it catches the thing you were about to do by accident, immediately, before it is anybody else's problem — and treating it as enforcement is a category error.

The flag also has honest uses. A commit in the middle of a debugging session, a work-in-progress snapshot you are about to rebase away, a tree where the formatter itself is what is broken: all of these are reasons to commit something the checks hate. The reason that does not survive is "the check is wrong and I am in a hurry", because the next section is where that goes.

## The refusal that is not the committer's to switch off

```console runnable
$ git push origin main > ../p1.log 2>&1; echo "push exit status $?"
push exit status 1

$ cat ../p1.log
remote: server: src/backup.sh:8: echo with an option is not portable, use printf [echoe]        
remote: server: 0 unformatted, 1 problems, 0 workflow errors        
remote: server: refusing 1e9aae61ea9e7a4f05e4487076cd8c1c3c79beb1        
To /home/learner/lab/testing-in-pipelines/linting/origin.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/testing-in-pipelines/linting/origin.git'
```

The push is rejected. The bare repository's `pre-receive` hook does to the arriving commit exactly what the client hook did to the index: `git archive` on the new value, extract, run the same `checks.sh`, relabel the output. The findings are the same two lines, the refusal names the commit it is refusing in full, and the hook exits 1, so git refuses the ref update.

The push output has three layers and all three are worth recognising. The lines beginning `remote:` are the hook's standard output relayed back across the connection, padded with trailing spaces by git; that relay is the only way a server-side hook can speak to the person pushing, and it is why the wording of these messages is worth as much care as an error message in an application. The line beginning with an exclamation mark is git's own report for the ref, naming the hook that declined. The last line is the summary, and the exit status is 1.

Nothing the committer did reached this. The flag they used skips hooks in their clone; this hook is in a repository they do not control. That is the whole structural point of the pair: the client hook tells you early, the server hook makes it true. A team that wants the second one does not need to trust that everybody installed the first.

## The commit that is accepted

```console runnable
$ sed -i "s|echo -e \"backup: kept.*|printf \"backup: kept %s\\\\n\" \"\$dir/current\"|" src/backup.sh

$ git add -A; git commit -m "fix the script for good" > ../c6.log 2>&1; echo "commit exit status $?"
commit exit status 0

$ cat ../c6.log
pre-commit: 0 unformatted, 0 problems, 0 workflow errors
[main fb3638c] fix the script for good
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git push origin main > ../p2.log 2>&1; echo "push exit status $?"
push exit status 0

$ cat ../p2.log
remote: server: 0 unformatted, 0 problems, 0 workflow errors        
To /home/learner/lab/testing-in-pipelines/linting/origin.git
 * [new branch]      main -> main

$ git --git-dir=../origin.git rev-parse --short main; git rev-parse --short HEAD
fb3638c
fb3638c
```

The `echo -e` becomes a `printf` again, the commit is made with the hook agreeing this time, and the push goes through. The server prints its summary — zero, zero, zero — and git reports a new branch, because the earlier push was rejected and main therefore never existed on the server. Both repositories now name the same commit.

One honest limitation, visible in that output. The hook loops over refs, not over commits, and the value it checks is the tip of what arrived: a push carrying four commits is four commits accepted on the strength of one check. For most teams that is the right trade — the tip is what anybody will check out, and checking every commit means the checks running once per commit in the push, which is slow and often fails on intermediate states that were never meant to stand alone. If you do want each of them, the list is `git rev-list "$old".."$new"`, with the forty-zero case for a new branch handled separately, and the cost is yours to measure.

## One source, three places

```console runnable
$ grep -n "checks.sh" .github/workflows/ci.yml hooks/pre-commit ../origin.git/hooks/pre-receive
.github/workflows/ci.yml:8:        run: sh tools/checks.sh
hooks/pre-commit:9:if sh "$tmp/tools/checks.sh" > "$tmp/out" 2>&1; then
../origin.git/hooks/pre-receive:13:	if sh "$tmp/tools/checks.sh" > "$tmp/out" 2>&1; then

$ grep -n "git archive" hooks/pre-commit ../origin.git/hooks/pre-receive
hooks/pre-commit:8:git archive "$tree" | tar -x -C "$tmp"
../origin.git/hooks/pre-receive:12:	git archive "$new" | tar -x -C "$tmp"

$ cat tools/cases.txt
fixtures/bad/noshebang.sh noshebang
fixtures/bad/nosetu.sh nosetu
fixtures/bad/bashism.sh bashism
fixtures/bad/echoe.sh echoe
fixtures/bad/tmpfile.sh tmpfile

$ sh tools/rules.sh; echo "rules exit status $?"
5 of 5 rules still fire
rules exit status 0

$ sed -i "s|\[echoe\]|[echoopt]|" tools/lint.sh

$ sh tools/rules.sh; echo "rules exit status $?"
disagrees: fixtures/bad/echoe.sh wanted echoe got echoopt
4 of 5 rules still fire
rules exit status 1

$ git checkout -- tools/lint.sh; sh tools/rules.sh
5 of 5 rules still fire
```

Three greps make the structure of this lesson visible. `checks.sh` is named once in the workflow, once in the client hook and once in the server hook, and nowhere else: the workflow runs it in the workspace, and the two hooks run it on a tree they extracted, through the same two commands in both. There is one definition of what this project considers correct, and three places that ask it.

That is the arrangement to copy. The alternative — a workflow that runs one set of commands, a hook that runs a shorter set because it has to be quick, and a server that runs a third — produces the worst failure mode in this whole area: a commit that passed everything a person can run locally and is refused by something they cannot run at all.

The last part is the linter's own test suite. `cases.txt` names five fixtures and the one rule each of them breaks, each fixture a file that does one wrong thing and nothing else. `rules.sh` runs the linter over each fixture, collects the tags it reported, and compares them with the table: five of five, exit status 0. Then one rule's tag is renamed, which is as small as a mistake gets, and the suite names the fixture that disagreed, what the table wanted and what the rule produced — four of five, exit status 1. Undoing the edit brings the agreement back.

A linter needs this more than most tools, because of how its failure looks. A rule that has stopped matching reports nothing, and a tool that reports nothing is exactly what a clean tree looks like. The tags exist for this: they let the suite ask which rule fired without matching the prose of a message, so the message can be reworded whenever it would help a reader. [[ci-fundamentals]] makes the general argument for checks that are the same wherever they run, [[attributes-and-portability]] covers the one class of formatting git itself can enforce on the way in and out of the repository, and [[delivery]] is where these same three places appear again with publishing rather than merging as the question.
```task
id: lint-make-the-job-pass
title: Make the lint job pass
goal: |
  `~/lab/testing-in-pipelines/formatting` holds the lab: a clone `work` with the entry point in `tools`, the workflow in `.github/workflows/ci.yml`, and `src/backup.sh` with its four problems intact.

  Run the entry point and record its exit status. Then fix all four problems — the formatter does one of them for you, the other three are yours — and run the entry point again. Finally run the lint job the way the lesson does, in the image, with the working directory bound and `actionlint` lent to the container.

  Write four files in the lab directory:

  - `before.txt`: the exit status of the entry point before you fixed anything;
  - `after.txt`: its exit status afterwards;
  - `clean.txt`: `yes` if its summary line reports zero of all three, `no` otherwise;
  - `job.txt`: the exit status of the lint job run.
hints:
  - 'The formatter has a write mode, and in that mode it is not reporting a problem, so its exit status says nothing about the three that are left.'
  - 'Each lint message names the file, the line and the rule: a missing option, a fixed path under the temporary directory, and a non-portable echo.'
  - 'The job needs three things that do not come for free here: the image, the repository, and the one tool the image has never heard of.'
  - 'Redirect the job output to a file and echo the status on the next line, or the status you read will be the last command in a pipeline.'
checks:
  - name: The entry point refused the tree it started with
    run: 'cd /home/learner/lab/testing-in-pipelines/formatting && cat before.txt'
    expect: "1"
  - name: And agrees with it now
    run: 'cd /home/learner/lab/testing-in-pipelines/formatting && cat after.txt'
    expect: "0"
  - name: All three tools found nothing
    run: 'cd /home/learner/lab/testing-in-pipelines/formatting && cat clean.txt'
    expect: "yes"
  - name: So the lint job passes
    run: 'cd /home/learner/lab/testing-in-pipelines/formatting && cat job.txt'
    expect: "0"
setup: |
  LINT_DIR=/home/learner/lab/testing-in-pipelines/formatting
  @include shared/lint-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/formatting
  cd $D/work
  sh tools/checks.sh > $D/ck0.log 2>&1
  echo $? > $D/before.txt
  sh tools/fmt.sh --write src/backup.sh > /dev/null
  sed -i '/^# Copies/a set -u' src/backup.sh
  sed -i '/^dir=/a keep=$(mktemp -d)' src/backup.sh
  sed -i 's|/tmp/backup.marker|"$keep/backup.marker"|' src/backup.sh
  sed -i 's|echo -e .*|printf "backup: kept %s\\n" "$dir/current"|' src/backup.sh
  sh tools/checks.sh > $D/ck1.log 2>&1
  echo $? > $D/after.txt
  if grep -q '^checks: 0 unformatted, 0 problems, 0 workflow errors$' $D/ck1.log; then echo yes > $D/clean.txt; else echo no > $D/clean.txt; fi
  act push -W .github/workflows/ci.yml --job lint -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --container-options "-v /usr/local/bin/actionlint:/usr/local/bin/actionlint:ro" > $D/job.log 2>&1
  echo $? > $D/job.txt
```
```task
id: lint-the-hook-reads-the-index
title: Refuse a clean desk, accept a dirty one
goal: |
  `~/lab/testing-in-pipelines/staging` holds the same lab, with the hook waiting in `hooks/pre-commit` and not installed.

  Install it, fix the script, and commit the fix so that the repository has a good version of it to hand.

  Then arrange the first of the lesson's two awkward states: the broken line staged, and the working tree put back the way the last commit has it. Note the two-character status code for the file, and try to commit.

  Then arrange the inverse: an index that holds a change the checks are happy with — append a comment to `src/deploy.sh` — and the broken line present in the working tree only. Commit that, and then run the entry point by hand.

  Write four files in the lab directory:

  - `code.txt`: the two-character status code for `src/backup.sh` in the first state;
  - `refused.txt`: the exit status of the commit attempted in that state;
  - `accepted.txt`: the exit status of the commit attempted in the second state;
  - `tree.txt`: the exit status of the entry point run by hand straight after that commit.
hints:
  - 'A hook that is not executable is ignored without a word.'
  - 'Restoring one path into the working tree from a commit, while leaving the index as it is, is one `git restore` with a source and a worktree option.'
  - 'The short status prints two columns: the index against the last commit, then the working tree against the index.'
  - 'Staging everything in the first state leaves the index equal to the last commit, which is why the second state needs a real change staged as well.'
checks:
  - name: The file differed from the commit in both places at once
    run: 'cd /home/learner/lab/testing-in-pipelines/staging && cat code.txt'
    expect: "MM"
  - name: And the commit was refused, clean working tree and all
    run: 'cd /home/learner/lab/testing-in-pipelines/staging && cat refused.txt'
    expect: "1"
  - name: The commit with a clean index went through
    run: 'cd /home/learner/lab/testing-in-pipelines/staging && cat accepted.txt'
    expect: "0"
  - name: While the working tree it left behind still fails the checks
    run: 'cd /home/learner/lab/testing-in-pipelines/staging && cat tree.txt'
    expect: "1"
setup: |
  LINT_DIR=/home/learner/lab/testing-in-pipelines/staging
  @include shared/lint-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/staging
  cd $D/work
  cp hooks/pre-commit .git/hooks/pre-commit
  chmod +x .git/hooks/pre-commit
  sh tools/fmt.sh --write src/backup.sh > /dev/null
  sed -i '/^# Copies/a set -u' src/backup.sh
  sed -i '/^dir=/a keep=$(mktemp -d)' src/backup.sh
  sed -i 's|/tmp/backup.marker|"$keep/backup.marker"|' src/backup.sh
  sed -i 's|echo -e .*|printf "backup: kept %s\\n" "$dir/current"|' src/backup.sh
  git add -A
  git commit -m "fix the backup script" > $D/c0.log 2>&1
  sed -i 's|printf "backup: kept|echo -e "backup: kept|' src/backup.sh
  git add -A
  git restore --source=HEAD --worktree src/backup.sh
  git status --short src/backup.sh | cut -c1-2 > $D/code.txt
  git commit -m "a commit that should not happen" > $D/c1.log 2>&1
  echo $? > $D/refused.txt
  git add -A
  printf '%s\n' '# A comment the suite does not mind.' >> src/deploy.sh
  git add src/deploy.sh
  sed -i 's|printf "backup: kept|echo -e "backup: kept|' src/backup.sh
  git commit -m "a comment, and a mess left on the desk" > $D/c2.log 2>&1
  echo $? > $D/accepted.txt
  sh tools/checks.sh > $D/ck.log 2>&1
  echo $? > $D/tree.txt
```
```task
id: lint-the-server-refuses
title: Earn the push
goal: |
  `~/lab/testing-in-pipelines/serving` holds the same lab, with no hook installed in the clone and the server-side hook already in place in `origin.git`.

  The commit at the tip of `work` is the one with the four problems. Push main and read what comes back. Then fix the script, commit, and push again.

  Write four files in the lab directory:

  - `push1.txt`: the exit status of the first push;
  - `named.txt`: `yes` if the server's refusal named the commit you pushed, `no` otherwise;
  - `push2.txt`: the exit status of the second push;
  - `server.txt`: `yes` if main in the bare repository is now the commit at the tip of `work`, `no` otherwise.
hints:
  - 'The server quotes the commit it is refusing in full, forty characters, not abbreviated.'
  - 'Every line the hook prints arrives in the push output with a prefix git adds, and with padding after it.'
  - 'Nothing stops the commit itself here, because the client hook was never installed in this clone.'
  - 'A bare repository is read with the option that names a git directory, since it has no working tree to stand in.'
checks:
  - name: The first push was refused
    run: 'cd /home/learner/lab/testing-in-pipelines/serving && cat push1.txt'
    expect: "1"
  - name: And the refusal named the commit that arrived
    run: 'cd /home/learner/lab/testing-in-pipelines/serving && cat named.txt'
    expect: "yes"
  - name: The second push was accepted
    run: 'cd /home/learner/lab/testing-in-pipelines/serving && cat push2.txt'
    expect: "0"
  - name: So the server and the clone name the same commit
    run: 'cd /home/learner/lab/testing-in-pipelines/serving && cat server.txt'
    expect: "yes"
setup: |
  LINT_DIR=/home/learner/lab/testing-in-pipelines/serving
  @include shared/lint-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/serving
  cd $D/work
  S=$(git rev-parse HEAD)
  git push origin main > $D/p1.log 2>&1
  echo $? > $D/push1.txt
  if grep -q "server: refusing $S" $D/p1.log; then echo yes > $D/named.txt; else echo no > $D/named.txt; fi
  sh tools/fmt.sh --write src/backup.sh > /dev/null
  sed -i '/^# Copies/a set -u' src/backup.sh
  sed -i '/^dir=/a keep=$(mktemp -d)' src/backup.sh
  sed -i 's|/tmp/backup.marker|"$keep/backup.marker"|' src/backup.sh
  sed -i 's|echo -e .*|printf "backup: kept %s\\n" "$dir/current"|' src/backup.sh
  git add -A
  git commit -m "fix the backup script" > $D/c1.log 2>&1
  git push origin main > $D/p2.log 2>&1
  echo $? > $D/push2.txt
  if [ "$(git --git-dir=$D/origin.git rev-parse main)" = "$(git rev-parse HEAD)" ]; then echo yes > $D/server.txt; else echo no > $D/server.txt; fi
```
```task
id: lint-pin-the-rules
title: Tidy a fixture, break the suite
goal: |
  `~/lab/testing-in-pipelines/ruling` holds the same lab, with the linter's case table in `tools/cases.txt` and its five fixtures under `fixtures/bad`.

  Somebody tidying up decides that a script in the fixtures directory without `set -u` looks sloppy, and appends that line to `fixtures/bad/nosetu.sh`. Nothing about the project's code changes, and no check complains.

  Make that edit and run the rules suite. Read the line it prints about the disagreement, then undo the edit and run the suite again.

  Write four files in the lab directory:

  - `after.txt`: the exit status of the suite with the edit in place;
  - `which.txt`: the fixture the disagreement names, exactly as the line spells it;
  - `got.txt`: what the line says that fixture produced;
  - `restored.txt`: the exit status of the suite after the edit is undone.
hints:
  - 'The suite runs the linter over each fixture and compares the tags it collected with the table.'
  - 'A rule that reports nothing and a file with nothing wrong in it look identical from outside, which is what the table is for.'
  - 'The disagreement line names the fixture, then what the table wanted, then what came back.'
  - 'Undoing one edit to a tracked file is a checkout of that path.'
checks:
  - name: The suite refused the tidied fixture
    run: 'cd /home/learner/lab/testing-in-pipelines/ruling && cat after.txt'
    expect: "1"
  - name: Naming the fixture that stopped being a bad example
    run: 'cd /home/learner/lab/testing-in-pipelines/ruling && cat which.txt'
    expect: "fixtures/bad/nosetu.sh"
  - name: And saying the rule reported nothing for it
    run: 'cd /home/learner/lab/testing-in-pipelines/ruling && cat got.txt'
    expect: "nothing"
  - name: Undoing the edit brings the agreement back
    run: 'cd /home/learner/lab/testing-in-pipelines/ruling && cat restored.txt'
    expect: "0"
setup: |
  LINT_DIR=/home/learner/lab/testing-in-pipelines/ruling
  @include shared/lint-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/ruling
  cd $D/work
  printf '%s\n' 'set -u' >> fixtures/bad/nosetu.sh
  sh tools/rules.sh > $D/r1.log 2>&1
  echo $? > $D/after.txt
  sed -n 's/^disagrees: \([^ ]*\) .*/\1/p' $D/r1.log > $D/which.txt
  sed -n 's/^disagrees: .* got \(.*\)$/\1/p' $D/r1.log > $D/got.txt
  git checkout -- fixtures/bad/nosetu.sh
  sh tools/rules.sh > $D/r2.log 2>&1
  echo $? > $D/restored.txt
```
```quiz
id: lint-refused-with-a-clean-file
question: "A commit is refused by the `pre-commit` hook, with a finding against `src/backup.sh`. You check that file: `git diff HEAD -- src/backup.sh` prints nothing, so what is on disk is byte for byte what the last commit holds. What is going on?"
options:
  - id: a
    text: "The hook checked the index, which still holds a version with the problem in it; what is on disk was never read"
    correct: true
  - id: b
    text: "The hook checked the last commit, because that is what `git archive` gives it, and the problem is in the last commit"
  - id: c
    text: "The scratch directory from an earlier run was left behind, so the hook checked a stale copy"
  - id: d
    text: "A finding against a file that matches the last commit can only be stale output, and the refusal is a bug in the hook"
explanation: |
  The hook's first line is `git write-tree`, which writes out the index — the staged content, which is exactly what the commit would record — and the tree it extracts and checks is that one. So the subject of a `pre-commit` hook is the proposed commit, and the working tree is neither read nor touched. The state in the question is reached in one command: restore the file into the working tree from the last commit without touching the index, and now the good version is on disk while the broken version is staged, which the short status spells `MM`. Answer **b** names the right command and the wrong argument: `git archive` is given the tree that `git write-tree` just produced, not `HEAD`. The lesson's second experiment is the mirror image of this one — an index the hook is happy with and a working tree that still fails the same checks — and both are correct at once, because a commit and a desk are different things.
```
```quiz
id: lint-what-no-verify-reaches
question: "Somebody commits with `git commit --no-verify` and pushes. The push is refused by the server, quoting the same finding the client hook would have printed. Which account of that pair is right?"
options:
  - id: a
    text: "The client hook is a file in their own clone and theirs to skip; the server hook is in a repository they do not control, so the same checks are advice at one end and a condition at the other"
    correct: true
  - id: b
    text: "The flag should have skipped the server hook too, and the refusal is a misconfiguration"
  - id: c
    text: "The server hook ran because the client hook did not; had the client hook run and passed, the server would have taken its word for it"
  - id: d
    text: "The client hook is redundant and should be removed, since the server catches everything it would have caught"
explanation: |
  `--no-verify` on `git commit` skips the hooks that commit runs — `pre-commit` and `commit-msg` — and it is one of four or five equally easy ways to get past a file that lives in your own clone: delete it, remove its executable bit, edit the rule out, or point `core.hooksPath` elsewhere. None of them needs anybody's permission, which is why a client-side hook is a convenience for the person committing rather than enforcement. The server's copy is enforcement precisely because its clone is not theirs. Answer **c** describes a protocol that does not exist: nothing travels from the client hook to the server, and a server that trusted such a claim would be trusting the one party with a reason to lie. Answer **d** has a true premise and the wrong conclusion — the client hook's value is not coverage but latency, catching a one-character mistake in a second rather than at the end of a push, and that is worth keeping even though it can be walked past.
```
```quiz
id: lint-what-the-job-needs
question: "The lint job here runs with the image named explicitly, the working directory bound, and one binary mounted read-only. What is each of those three for, and what would the job do without the bind?"
options:
  - id: a
    text: "The image supplies a shell and the text tools, the bind supplies the repository to check, the mount supplies the one tool the image has never heard of; without the bind the script would find no files to check"
    correct: true
  - id: b
    text: "The bind is a speed optimisation; without it the repository would be copied in instead, slower but otherwise identical"
  - id: c
    text: "Without the bind the job would check the last commit rather than the working tree, which is what a hosted runner does in any case"
  - id: d
    text: "The mount is unnecessary, since the image would install the missing tool when the script asked for it"
explanation: |
  Each flag closes one gap that a hosted runner closes with a step. There is no `actions/checkout` reachable here, so the repository arrives through `--bind`, which hands the working directory to the container at its own path; the default executor on this machine is the opposite problem, with every tool installed and a workspace that is an empty cache directory; and `actionlint` is a single static binary, so lending it read-only is enough. Answer **d** fails on the sandbox having no network, and would be a bad idea with one: a job that installs its own tools is a job whose results depend on when it ran. Answer **c** is worth being clear about, because the difference it names is real but pointed the other way: a bound run tests the working tree, uncommitted edits included, which is exactly why the previous lesson's recorder refuses to write a record while the tree is dirty.
```
```quiz
id: lint-why-the-case-table
question: "The linter has five rules, and beside it a table naming five fixtures and the one rule each of them breaks. Why is that table worth maintaining?"
options:
  - id: a
    text: "Because a rule that has stopped matching reports nothing, and a tool that reports nothing looks exactly like a clean tree"
    correct: true
  - id: b
    text: "Because the linter reads the table to know which rules to apply to which files"
  - id: c
    text: "So that the linter can be run against the fixtures instead of the source, which is much faster"
  - id: d
    text: "Because any tool that gates a commit must be tested to the same standard as the code it gates"
explanation: |
  Every other kind of tool fails loudly. A linter fails silently: the output of a broken rule and the output of a clean file are both nothing, so the day a pattern stops matching is the day the rule quietly stops existing, and nobody finds out until the problem it guarded against reaches production. The table makes that visible by asserting the other direction — this file must still produce this tag — and the bracketed tags are what let it assert about which rule fired rather than about the wording of a message, so the message can be reworded whenever a reader would be better served. The drift comes from both sides, too: the lesson renames a tag in the linter, and the task appends a line to a fixture, which is the more insidious case because nothing about the project's own code changed and no check complained. Answer **b** has it backwards — the rules live in the linter and the table is read only by its suite — and **c** describes running the linter on files nobody ships.
```
