---
id: many-repositories-and-targeted-builds
title: "Many repositories and targeted builds"
summary: "Two problems wear the same clothes: running one command across twenty repositories, and running one build across twenty directories inside a single repository. This lesson does the first with `git for-each-repo` over a configured list, watching what `--keep-going` changes, and the second with `git diff --name-only --merge-base` feeding a dependency-aware selection script — along with the reason the two-dot diff everyone reaches for first selects too much."
minutes: 85
objectives:
  - "Store a list of repository paths in a multi-valued configuration key"
  - "Run one Git command in every repository with `git for-each-repo --config`"
  - "Tell the difference `--keep-going` makes to the output and the exit status"
  - "Read the failure a missing path produces"
  - "Compare `git diff main`, `git diff main...HEAD` and `git diff --merge-base main`"
  - "Explain why a two-dot diff selects build roots that were never touched"
  - "Turn changed paths into affected build roots through a dependency list"
  - "Run only the builds the change requires"
sources:
  - title: "git-for-each-repo(1)"
    url: https://git-scm.com/docs/git-for-each-repo
  - title: "git-diff(1), --merge-base"
    url: https://git-scm.com/docs/git-diff
  - title: "gitrevisions(7), the two-dot and three-dot forms"
    url: https://git-scm.com/docs/gitrevisions#_dotted_range_notations
resources:
  - title: "git-merge-base(1)"
    url: https://git-scm.com/docs/git-merge-base
    kind: reference
    note: "The commit every selection in the second half is measured from."
  - title: "git-maintenance(1), the repo list"
    url: https://git-scm.com/docs/git-maintenance#Documentation/git-maintenance.txt-repo
    kind: reference
    note: "The configured list of repositories that `for-each-repo` was built for."
---

## Twenty repositories and one question

Nobody sets out to have twenty repositories. They arrive: a service here, a library there, a tools repository somebody started in 2019. Then a question arrives that applies to all of them at once — which branch is each one on, has anyone pushed since Friday, do they all have the same hook installed — and the answer is a loop.

The lab has three repositories standing in for the twenty, each with an origin that is one commit ahead, and an empty repository called `control` whose only job will be to hold the list.

```console runnable
$ ls
control
remotes
repos
works

$ ls repos remotes
remotes:
bakery.git
mill.git
yard.git

repos:
bakery
mill
yard

$ git -C repos/yard log --oneline
b65ed31 yard: the hours
c241cf9 yard: the first page

$ git -C repos/yard status -sb
## main...origin/main
```

## The loop everyone writes first

```console runnable
$ for d in repos/*; do git -C "$d" log --oneline -1; done
343b629 bakery: the hours
fc52168 mill: the hours
b65ed31 yard: the hours

$ for d in repos/*; do echo "== $d"; git -C "$d" status -sb; done
== repos/bakery
## main...origin/main
== repos/mill
## main...origin/main
== repos/yard
## main...origin/main
```

There is nothing wrong with that loop, and for three directories in one parent it is the right answer. It stops being the right answer the moment the repositories are not all in one directory, or the list has exceptions, or you want the same list in a scheduled job as on your terminal.

Notice the order, too: the shell expanded `repos/*` alphabetically, so the bakery came first. A list you maintain has the order you gave it.

## A list Git can read

`git for-each-repo` takes its list from configuration: a multi-valued key whose values are paths. Any key will do — `git maintenance register` uses `maintenance.repo`, and the lesson on [[maintenance-and-integrity]] goes into what that does with it — so here the list goes in a key of our own, in the local configuration of the `control` repository.

```console runnable
$ cd control

$ git config --local --add yard.repo /home/learner/lab/monorepo-operations/many/repos/yard

$ git config --local --add yard.repo /home/learner/lab/monorepo-operations/many/repos/bakery

$ git config --local --add yard.repo /home/learner/lab/monorepo-operations/many/repos/mill

$ git config get --all yard.repo
/home/learner/lab/monorepo-operations/many/repos/yard
/home/learner/lab/monorepo-operations/many/repos/bakery
/home/learner/lab/monorepo-operations/many/repos/mill

$ grep -A 3 yard .git/config
	email = day@yard.example
[yard]
	repo = /home/learner/lab/monorepo-operations/many/repos/yard
	repo = /home/learner/lab/monorepo-operations/many/repos/bakery
	repo = /home/learner/lab/monorepo-operations/many/repos/mill
```

`git config --local --add` appends rather than replaces, which is what makes a multi-valued key. `git config get --all` prints every value in the order they appear in the file, and the file itself shows why: three `repo =` lines under one `[yard]` section.

Storing the list in `control` rather than in the global configuration keeps it with the project. Running `git for-each-repo` from inside `control` is then enough to pick it up, because configuration is read from the repository you are standing in.

## One command, every repository

```console runnable
$ git for-each-repo --config=yard.repo -- log --oneline -1
b65ed31 yard: the hours
343b629 bakery: the hours
fc52168 mill: the hours

$ git for-each-repo --config=yard.repo -- rev-parse --show-toplevel
/home/learner/lab/monorepo-operations/many/repos/yard
/home/learner/lab/monorepo-operations/many/repos/bakery
/home/learner/lab/monorepo-operations/many/repos/mill

$ git for-each-repo --config=yard.repo -- branch --show-current
main
main
main
```

Everything after `--` is handed to `git` in each repository in turn, in the order the values appear. The output is the plain output of each run, one after another, with nothing to say where one stops and the next starts — which is why `rev-parse --show-toplevel` is a useful thing to run first when you are not sure the list is what you think it is.

Two things it does not do are worth stating. It does not run a shell: `-- log --oneline -1` is a Git command, not a command line, so pipes, redirections and `&&` belong outside, around the whole `for-each-repo`. And it does not run anything in parallel; this is a loop, in order, one at a time.

## Fetching everything at once

```console runnable
$ git for-each-repo --config=yard.repo -- fetch --quiet

$ git for-each-repo --config=yard.repo -- status -sb
## main...origin/main [behind 1]
## main...origin/main [behind 1]
## main...origin/main [behind 1]

$ git for-each-repo --config=yard.repo -- log --oneline main..origin/main
87eabca yard: a note
84dcad0 bakery: a note
6f93202 mill: a note
```

This is the use the command was built for. Three fetches, no output because of `--quiet`, and then every repository reports `behind 1` — each origin had a commit nobody had collected.

`main..origin/main` then shows what arrived in each one. Reading that list across twenty repositories in a single screen is the sort of thing that makes a morning shorter.

## When the command fails in one of them

```console runnable
$ git for-each-repo --config=yard.repo -- rev-parse --verify --short wip
fatal: Needed a single revision

$ git for-each-repo --keep-going --config=yard.repo -- rev-parse --verify --short wip
fatal: Needed a single revision
fatal: Needed a single revision
b612cc6
```

Only the mill has a branch called `wip`. Without `--keep-going`, the first failure ends the whole run: one `fatal: Needed a single revision`, status 128, and the bakery and the mill were never visited. That is the right default for a command you are about to depend on, and the wrong one for a sweep.

With `--keep-going` every repository is visited, the two failures are reported as they happen, and the mill prints its answer. The exit status is 1 rather than 128 — not the status of the last command, and not zero: it means *something in here failed*, which is exactly what a sweep should tell its caller.

## When one of them is not there

```console runnable
$ git config --local --add yard.repo /home/learner/lab/monorepo-operations/many/repos/orchard

$ git config get --all yard.repo
/home/learner/lab/monorepo-operations/many/repos/yard
/home/learner/lab/monorepo-operations/many/repos/bakery
/home/learner/lab/monorepo-operations/many/repos/mill
/home/learner/lab/monorepo-operations/many/repos/orchard

$ git for-each-repo --keep-going --config=yard.repo -- branch --show-current
main
main
main
fatal: cannot change to '/home/learner/lab/monorepo-operations/many/repos/orchard': No such file or directory

$ git config --local --unset yard.repo /home/learner/lab/monorepo-operations/many/repos/orchard

$ git config get --all yard.repo | wc -l
3
```

A path that does not exist produces `fatal: cannot change to …`, from `for-each-repo` itself rather than from the command. Stale entries are the normal state of a list like this — repositories get archived, moved and renamed — which is another reason `--keep-going` belongs in anything scheduled.

`git config --local --unset yard.repo <value>` removes one value from a multi-valued key by matching the value. Without that second argument the command refuses, because it will not guess which of the four you meant.

## Collecting the output

```console runnable
$ git for-each-repo --config=yard.repo -- log --oneline -1 > ../tips.txt

$ cat ../tips.txt
b65ed31 yard: the hours
343b629 bakery: the hours
fc52168 mill: the hours
```

Redirection goes around the whole command, not inside it, and the result is an ordinary file of ordinary lines. That is the shape of a sweep that runs nightly: one `for-each-repo`, one file, one diff against yesterday's.

## The other kind of many

The second half of this lesson is the same problem turned inside out: not twenty repositories, but one repository with twenty things in it that build separately. Nobody wants to rebuild all twenty because one of them changed.

```console runnable
$ cd ../works && ls
README.md
apps
deps
libs
policy

$ cat deps
apps/gate: libs/clock
apps/oven: libs/clock libs/dough
libs/clock:
libs/dough:

$ git log --oneline --all --decorate --graph
* 4d78487 (main) works: order the flour
| * 7cac921 (HEAD -> rota) works: wind the clock and repaint the gate
|/  
* c481b10 works: a front page
* a990c81 works: four roots and a dependency list

$ git branch --show-current
rota
```

Four build roots, each with a `build.sh`, and a `deps` file saying which root needs which: the gate needs the clock, the oven needs the clock and the dough. The branch `rota` touched the clock and the gate. Meanwhile `main` has moved on by one commit that ordered some flour.

## Which files changed, honestly

This is the step that everybody gets wrong once.

```console runnable
$ git diff --name-only main
apps/gate/source.txt
libs/clock/source.txt
libs/dough/order.txt

$ git diff --name-only --merge-base main
apps/gate/source.txt
libs/clock/source.txt

$ git diff --name-only main...HEAD
apps/gate/source.txt
libs/clock/source.txt

$ git merge-base main HEAD
c481b1019cc0867392a6d0663f16a6328077988a

$ git log --oneline -1 $(git merge-base main HEAD)
c481b10 works: a front page
```

Three commands, two answers.

`git diff --name-only main` compares the tip of `main` with the working tree. It lists `libs/dough/order.txt` — a file this branch never touched. That file is in `main` and not in `rota`, so from the diff's point of view it was deleted, and a selection script reading that list would rebuild the oven for nothing. On a busy `main` this is not a small error: the list grows with every commit anyone else lands.

`git diff --name-only --merge-base main` compares the *merge base* — the commit where the branch left `main` — with the working tree. That is the question you meant: what did this branch do.

`git diff --name-only main...HEAD` gives the same answer, which is what the three-dot form means in a diff. The difference is that the three-dot form compares two commits, so it cannot see uncommitted work, while `--merge-base` is an ordinary diff with its left-hand side computed for you and therefore includes the working tree. For a build selection running on a checked-out branch with local changes, that is usually the one you want.

`git merge-base main HEAD` prints the commit itself, which is worth looking at once so the rest stops being magic: it is the front page commit, the last one the two branches share.

## From changed files to affected roots

A list of files is not a list of things to build. Two steps turn one into the other: find the root that owns each path, then add every root that depends on one of those.

```console runnable
$ sed -n "/^set -eu/,$ p" policy/affected
set -eu
deps_file=${1:-deps}
all=$(sed -e 's/:.*//' "$deps_file")
hit=""

mark() {
  case " $hit " in
    *" $1 "*) return 1 ;;
  esac
  hit="$hit $1"
  return 0
}

while read -r path; do
  for root in $all; do
    case "$path" in
      "$root"/*) mark "$root" || true ;;
    esac
  done
done

again=1
while [ "$again" = 1 ]; do
  again=0
  for root in $all; do
    case " $hit " in
      *" $root "*) continue ;;
    esac
    for dep in $(sed -n -e "s|^$root: ||p" "$deps_file"); do
      case " $hit " in
        *" $dep "*) mark "$root" && again=1 ;;
      esac
    done
  done
done

for root in $all; do
  case " $hit " in
    *" $root "*) printf '%s\n' "$root" ;;
  esac
done
```

The first loop reads paths and marks the root that owns each one, by asking whether the path is inside it. `mark` keeps the list free of repeats and reports whether it actually added something.

The second loop is the closure, and it repeats until a pass adds nothing. One pass is not enough as soon as dependencies chain: if the oven needs the dough and the dough needs the clock, a change to the clock reaches the oven only on the second pass. Running until nothing changes is the simplest correct answer, and for a list of this size the cost does not matter.

The last loop prints the result in the order the roots appear in `deps`, so the output is stable — a selection that comes out in a different order every run is one nobody can diff.

## Selecting

```console runnable
$ git diff --name-only --merge-base main | ./policy/affected
apps/gate
apps/oven
libs/clock

$ git diff --name-only main | ./policy/affected
apps/gate
apps/oven
libs/clock
libs/dough

$ printf "libs/dough/source.txt\n" | ./policy/affected
apps/oven
libs/dough

$ printf "README.md\n" | ./policy/affected
```

The honest list selects three roots: the clock because it changed, the gate because it changed, and the oven because it depends on the clock. The dough is left out, which is the entire point.

The two-dot list selects four. The extra one is the dough, pulled in by that file `main` added, and with it everything that depends on the dough.

A change to a file no root owns — the README — selects nothing at all. Whether that should mean *build nothing* or *build everything* is a policy decision, not a technical one: a change to a top-level lock file or a CI definition usually ought to mean everything, and the usual way to say so is a rule in the script that marks every root when certain paths appear.

## Building only what is affected

```console runnable
$ git diff --name-only --merge-base main | ./policy/affected > ../affected.txt

$ cat ../affected.txt
apps/gate
apps/oven
libs/clock

$ while read -r root; do sh "$root/build.sh"; done < ../affected.txt
built apps/gate
built apps/oven
built libs/clock

$ wc -l < ../affected.txt
3
```

Three roots, three builds, in a loop over a file that anything can read. In a pipeline the same file is what you would pass to the test runner, upload as an artefact, or print in the job summary so the next person can see what was skipped and why — the practice that [[testing-in-pipelines]] builds on.

The last thing worth knowing is where this stops. Selection by changed path is only as good as the dependency list, and a dependency list maintained by hand will eventually be wrong. Every build system that does this properly derives the graph from the real imports instead. What the Git half gives you — the honest list of changed paths, measured from the merge base — is the same either way.

```console runnable
$ cd /home/learner/lab/monorepo-operations/many && ls
affected.txt
control
remotes
repos
tips.txt
works

$ cat tips.txt affected.txt
b65ed31 yard: the hours
343b629 bakery: the hours
fc52168 mill: the hours
apps/gate
apps/oven
libs/clock
```

## Practice

```task
id: many-build-the-list
title: Put three repositories in a list
goal: |
  Work in `~/lab/monorepo-operations/many`, which holds three repositories under `repos` and an empty one called `control`.

  In `control`'s own configuration, build a list under the key `yard.repo` holding the paths of `repos/yard`, `repos/bakery` and `repos/mill`, in that order. Then write the current tip of each repository, one per line, into `~/lab/monorepo-operations/many/tips.txt` using `git for-each-repo`.
hints:
  - 'A multi-valued key is built by adding to it, not by setting it.'
  - 'Use full paths; a relative path would be read relative to whichever directory the command happens to run in.'
  - 'Redirection belongs around the whole command — `for-each-repo` passes its arguments to Git, not to a shell.'
checks:
  - name: The list has three entries
    run: "cd /home/learner/lab/monorepo-operations/many/control && git config get --all yard.repo | wc -l"
    expect: "3"
  - name: The yard is first
    run: "cd /home/learner/lab/monorepo-operations/many/control && git config get --all yard.repo | head -1"
    expect: "/home/learner/lab/monorepo-operations/many/repos/yard"
  - name: The sweep visited all three
    run: "cd /home/learner/lab/monorepo-operations/many && wc -l < tips.txt"
    expect: "3"
  - name: In the order the list gives
    run: "cd /home/learner/lab/monorepo-operations/many && sed -e 's/^[0-9a-f]* //' -e 's/:.*//' tips.txt"
    expect: |
      yard
      bakery
      mill
setup: |
  MANY_DIR=/home/learner/lab/monorepo-operations/many
  @include shared/many-start.sh
solution: |
  cd ~/lab/monorepo-operations/many/control
  git config --local --add yard.repo /home/learner/lab/monorepo-operations/many/repos/yard
  git config --local --add yard.repo /home/learner/lab/monorepo-operations/many/repos/bakery
  git config --local --add yard.repo /home/learner/lab/monorepo-operations/many/repos/mill
  git config get --all yard.repo
  git for-each-repo --config=yard.repo -- log --oneline -1 > ../tips.txt
  cat ../tips.txt
```

```task
id: many-fetch-and-keep-going
title: Sweep past a repository that is not there
goal: |
  Work in `~/lab/monorepo-operations/many-fetch`. Build the same list in `control`, but add a fourth path, `repos/orchard`, which does not exist.

  Fetch in every repository in one command, surviving the missing one, and leave the combined output — the failure included — in `~/lab/monorepo-operations/many-fetch/sweep.txt`.
hints:
  - 'There is a flag that turns the first failure from the end of the run into one more line of output.'
  - 'The failure is reported on standard error, and you want it in the file too.'
  - 'A sweep that fails is still a sweep: do not let the non-zero exit status stop you from checking the file.'
checks:
  - name: The list has four entries
    run: "cd /home/learner/lab/monorepo-operations/many-fetch/control && git config get --all yard.repo | wc -l"
    expect: "4"
  - name: The missing one was reported
    run: "cd /home/learner/lab/monorepo-operations/many-fetch && grep -c 'cannot change to' sweep.txt"
    expect: "1"
  - name: The yard was fetched anyway
    run: "cd /home/learner/lab/monorepo-operations/many-fetch && git -C repos/yard rev-list --count main..origin/main"
    expect: "1"
  - name: So were the other two
    run: "cd /home/learner/lab/monorepo-operations/many-fetch && git -C repos/bakery rev-list --count main..origin/main && git -C repos/mill rev-list --count main..origin/main"
    expect: |
      1
      1
setup: |
  MANY_DIR=/home/learner/lab/monorepo-operations/many-fetch
  @include shared/many-start.sh
solution: |
  cd ~/lab/monorepo-operations/many-fetch/control
  git config --local --add yard.repo /home/learner/lab/monorepo-operations/many-fetch/repos/yard
  git config --local --add yard.repo /home/learner/lab/monorepo-operations/many-fetch/repos/bakery
  git config --local --add yard.repo /home/learner/lab/monorepo-operations/many-fetch/repos/mill
  git config --local --add yard.repo /home/learner/lab/monorepo-operations/many-fetch/repos/orchard
  git for-each-repo --keep-going --config=yard.repo -- fetch --quiet > ../sweep.txt 2>&1 || true
  cat ../sweep.txt
```

```task
id: many-changed-files-from-the-merge-base
title: List what the branch actually changed
goal: |
  Work in `~/lab/monorepo-operations/many-diff/works`, which is on the branch `rota` while `main` has moved on by a commit of its own.

  Write the files this branch changed — measured from the point where it left `main`, not from the tip of `main` — into `~/lab/monorepo-operations/many-diff/changed.txt`, and the merge base commit's short name into `~/lab/monorepo-operations/many-diff/base.txt`.
hints:
  - 'The tip of `main` is the wrong left-hand side; there is a flag that computes the right one.'
  - 'Two files changed on this branch. If you see three, you measured from the tip.'
  - '`git merge-base` prints the commit; `git rev-parse --short` shortens one.'
checks:
  - name: Two files, not three
    run: "cd /home/learner/lab/monorepo-operations/many-diff && wc -l < changed.txt"
    expect: "2"
  - name: The gate and the clock
    run: "cd /home/learner/lab/monorepo-operations/many-diff && cat changed.txt"
    expect: |
      apps/gate/source.txt
      libs/clock/source.txt
  - name: The flour order is not in it
    run: "cd /home/learner/lab/monorepo-operations/many-diff && grep -c dough changed.txt || true"
    expect: "0"
  - name: The merge base is the front page commit
    run: "cd /home/learner/lab/monorepo-operations/many-diff/works && git log --oneline -1 $(cat ../base.txt) | cut -d' ' -f2-"
    expect: "works: a front page"
setup: |
  MANY_DIR=/home/learner/lab/monorepo-operations/many-diff
  @include shared/many-start.sh
solution: |
  cd ~/lab/monorepo-operations/many-diff/works
  git diff --name-only --merge-base main > ../changed.txt
  git rev-parse --short $(git merge-base main HEAD) > ../base.txt
  cat ../changed.txt ../base.txt
```

```task
id: many-build-only-what-changed
title: Build only the roots the change reaches
goal: |
  Work in `~/lab/monorepo-operations/many-build/works`, which holds four build roots, a `deps` file and the selection script `policy/affected`.

  Select the roots affected by what the `rota` branch changed, write them to `~/lab/monorepo-operations/many-build/affected.txt`, and run each selected root's `build.sh`, collecting their output in `~/lab/monorepo-operations/many-build/built.txt`.
hints:
  - 'The script reads changed paths on standard input, one per line.'
  - 'Measure the change from the merge base, or the selection will include a root nobody touched.'
  - 'Three roots should come out: two that changed and one that depends on a change.'
checks:
  - name: Three roots were selected
    run: "cd /home/learner/lab/monorepo-operations/many-build && wc -l < affected.txt"
    expect: "3"
  - name: The gate, the oven and the clock
    run: "cd /home/learner/lab/monorepo-operations/many-build && cat affected.txt"
    expect: |
      apps/gate
      apps/oven
      libs/clock
  - name: The dough was left alone
    run: "cd /home/learner/lab/monorepo-operations/many-build && grep -c dough affected.txt || true"
    expect: "0"
  - name: And only those three were built
    run: "cd /home/learner/lab/monorepo-operations/many-build && cat built.txt"
    expect: |
      built apps/gate
      built apps/oven
      built libs/clock
setup: |
  MANY_DIR=/home/learner/lab/monorepo-operations/many-build
  @include shared/many-start.sh
solution: |
  cd ~/lab/monorepo-operations/many-build/works
  git diff --name-only --merge-base main | ./policy/affected > ../affected.txt
  cat ../affected.txt
  while read -r root; do sh "$root/build.sh"; done < ../affected.txt > ../built.txt
  cat ../built.txt
```

## Check yourself

```quiz
id: many-for-each-repo-shell
question: "You want a sweep that prints each repository's path followed by its branch. Which of these does `git for-each-repo` support?"
options:
  - id: a
    text: "Neither; the arguments after `--` are a single Git command, so the pairing has to be done outside, or by running a Git command that prints both"
    correct: true
  - id: b
    text: "`-- 'rev-parse --show-toplevel && branch --show-current'`, quoted as one argument"
  - id: c
    text: "`-- sh -c 'pwd; git branch --show-current'`, because the first argument may be any program"
  - id: d
    text: "Two `--config` keys, one per command"
explanation: |
  `for-each-repo` changes directory and runs `git` with the arguments you gave it. There is no shell, so no `&&` and no pipeline, and the first word is a Git subcommand rather than a program. When a sweep needs two commands or any shell syntax, the loop goes in the shell — and at that point `git -C` in a `for` loop is the simpler tool.
```

```quiz
id: many-keep-going-status
question: "A nightly sweep runs `git for-each-repo --keep-going --config=maintenance.repo -- fetch`. One of twelve repositories has been deleted. What does the job see?"
options:
  - id: a
    text: "Eleven fetches, one `fatal: cannot change to …` on standard error, and exit status 1"
    correct: true
  - id: b
    text: "Eleven fetches and exit status 0, because `--keep-going` suppresses the failure"
  - id: c
    text: "One fetch and exit status 128, because the deleted repository ends the run"
  - id: d
    text: "Twelve attempts and exit status 128, the status of the failing command"
explanation: |
  `--keep-going` changes what happens after a failure, not whether the failure is reported: every entry is visited, every error is printed, and the run ends with 1 to say that something in it failed. The 128 in option c is what you get without the flag, where the first failure is the end of the run.
```

```quiz
id: many-two-dot-selection
question: "A pipeline selects build roots from `git diff --name-only origin/main`. The branch touched one library; the job rebuilds half the repository. Why?"
options:
  - id: a
    text: "The two-dot form compares the tip of `origin/main` with this branch, so everything landed on `origin/main` since the branch started is in the list"
    correct: true
  - id: b
    text: "`--name-only` reports directories as well as files, which widens the selection"
  - id: c
    text: "The dependency closure is being run twice"
  - id: d
    text: "`origin/main` is stale and has to be fetched before the diff"
explanation: |
  Those files really do differ between the two commits — they were added on `origin/main` — but the branch did not touch them, so rebuilding what depends on them is waste that grows with every commit anyone else lands. `--merge-base origin/main` or `origin/main...HEAD` asks the question the pipeline meant: what did this branch change.
```

```quiz
id: many-closure-passes
question: "The selection script's second loop repeats until a pass adds nothing, rather than running once. Which case needs the repetition?"
options:
  - id: a
    text: "A chain: the application depends on a library that depends on the library that changed"
    correct: true
  - id: b
    text: "Two applications depending on the same changed library"
  - id: c
    text: "A changed file that no root owns"
  - id: d
    text: "A root listed in `deps` with no dependencies of its own"
explanation: |
  One pass marks everything that depends directly on a changed root. The application in option a depends on something that only became affected during that pass, so it is picked up on the second — and a chain of three needs a third. Running until nothing changes is the simplest way to be right at any depth.
```
