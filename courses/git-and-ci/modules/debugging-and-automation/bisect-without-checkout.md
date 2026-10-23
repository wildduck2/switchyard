---
id: bisect-without-checkout
title: "Bisect without checkout"
summary: "A working tree with uncommitted work in the one file the search is about, which makes an ordinary bisect impossible: the first checkout refuses and the session never starts. This lesson runs the same search with `--no-checkout`, where Git moves a ref called `BISECT_HEAD` instead of the tree, and the test reads the commit out of the object store. It ends with the script that quietly reads the wrong tree, and with bare repositories, where none of this is optional."
minutes: 105
objectives:
  - "Explain why an ordinary bisect cannot start when the working tree has changes the checkout would overwrite"
  - "Start a session with `git bisect start --no-checkout` and read the commit under test from `BISECT_HEAD`"
  - "Write a predicate that uses `git cat-file -e`, `git show <rev>:<path>` and `git ls-tree` instead of the working tree"
  - "Check that predicate at known commits by pointing `BISECT_HEAD` at them with `git update-ref`"
  - "Inspect a running session through `refs/bisect/bad`, `refs/bisect/good-*` and the `.git/BISECT_*` files"
  - "Mark commits with `git bisect good` and `git bisect bad` with no argument, and confirm the tree never moves"
  - "Recognise a run script that reads the working tree under `--no-checkout` and reports nonsense"
  - "Bisect inside a bare repository, where `--no-checkout` is assumed"
sources:
  - title: "git-bisect(1)"
    url: https://git-scm.com/docs/git-bisect
  - title: "git-cat-file(1)"
    url: https://git-scm.com/docs/git-cat-file
  - title: "git-update-ref(1)"
    url: https://git-scm.com/docs/git-update-ref
resources:
  - title: "git-show(1)"
    url: https://git-scm.com/docs/git-show
    kind: reference
    note: "`git show <rev>:<path>` is the one-command way to read a file as it was at a commit, with no checkout."
  - title: "gitrevisions(7)"
    url: https://git-scm.com/docs/gitrevisions
    kind: reference
    note: "The `<rev>:<path>` syntax the predicate leans on, and why `v1^{commit}` is spelled that way."
---

## A tree you cannot touch

```console runnable
$ ls
look.sh
wrong.sh
yard

$ cd yard; git log --oneline | head -12
1960f67 a ninth note
3da5e21 an eighth note
f81a79b a seventh note
275cf07 tidy the readme
3530be7 a sixth note
a25aa75 document the retries
bdf539e a fifth note
4735a74 add retries to the limits
a8b9614 a fourth note
dcc17a5 tune the workers
329b6c5 a third note
928acde add the config directory

$ git status --short
 M conf/limits.yml

$ cat conf/limits.yml
workers: 8
timeout: 60
retries: 3
queue: 100

$ git show main:conf/limits.yml
workers: 8
timeout: 60
retries: 3

$ git rev-list --count v1..main
16
```

The atlas service keeps its limits in `conf/limits.yml`. Somewhere in the sixteen commits since `v1`, a `retries` key appeared, and the question is which commit added it.

Two things make this different from the searches in the previous lessons. The first is in `git status`: `conf/limits.yml` is modified and not committed. Somebody — you, an hour ago — was trying a `queue` setting, and `cat` shows four keys in the working tree where the committed version at `main` has three.

The second is that the test does not need a working tree at all. There is nothing to build and nothing to run: the whole question is whether one file at one commit contains one line. Reading a file at a commit is something Git can do without moving anything, and this lesson is about saying so.

## The checkout that will not happen

```console runnable
$ git bisect start main v1
Bisecting: 7 revisions left to test after this (roughly 3 steps)
error: Your local changes to the following files would be overwritten by checkout:
	conf/limits.yml
Please commit your changes or stash them before you switch branches.
Aborting

$ git bisect log
error: We are not bisecting.

$ git status --short
 M conf/limits.yml
```

An ordinary bisect starts by checking out a commit in the middle, and that is where this one stops. `error: Your local changes to the following files would be overwritten by checkout: conf/limits.yml`. The session is not half-started: `git bisect log` says we are not bisecting at all, and the tree is exactly as it was. Git declined cleanly.

The usual advice at this point is to commit the work or stash it. Both are real answers and both are irritating: committing half-finished configuration to find out when a key arrived is backwards, and a stash is one more thing to remember to restore — [[undo-and-recovery]] has the whole catalogue of ways a forgotten stash goes wrong.

The better answer is that the search does not need the tree. If the test reads objects, nothing has to be checked out, and nothing has to be put away first.

## A test that reads objects

```console runnable
$ cat ../look.sh
# read the commit under test out of the object store, never the working tree
if git cat-file -e BISECT_HEAD:conf/limits.yml 2>/dev/null; then
  git show BISECT_HEAD:conf/limits.yml | grep -q '^retries:' && exit 1
  exit 0
fi
git cat-file -e BISECT_HEAD:limits.yml 2>/dev/null && exit 0
exit 125

$ git update-ref BISECT_HEAD main; sh ../look.sh; print "at the tip: $?"
at the tip: 1

$ git update-ref BISECT_HEAD "v1^{commit}"; sh ../look.sh; print "at v1: $?"
at v1: 0

$ git update-ref BISECT_HEAD 32ec157; git show -s --format="%h %s" BISECT_HEAD; sh ../look.sh; print "no config at all: $?"
32ec157 drop the old limits file
no config at all: 125

$ git ls-tree BISECT_HEAD
100644 blob a4fe707faaaa4a242311f61dd75c021fe5ea641a	README.md
040000 tree aec624f6d35eb7b6b9fa7140ad3d1f166fecfa8e	notes

$ git show BISECT_HEAD:conf/limits.yml
fatal: path 'conf/limits.yml' exists on disk, but not in 'BISECT_HEAD'

$ git update-ref -d BISECT_HEAD; git rev-parse BISECT_HEAD 2>&1 | head -1
fatal: ambiguous argument 'BISECT_HEAD': unknown revision or path not in the working tree.
```

Three lines of logic, and not one of them looks at a file on disk.

`git cat-file -e <rev>:<path>` asks whether that path exists in that commit and answers with its exit status alone — no output, nothing written. If it does, `git show <rev>:<path>` prints the file as it was at that commit, straight out of the object store, and `grep` decides. If it does not, the script tries the old top-level `limits.yml`, because this project moved its config into `conf/` partway through and a commit from before the move has the key nowhere and the answer is plainly "not yet". And if neither path is there, the commit cannot answer the question at all: exit 125.

The revision in all of those is `BISECT_HEAD` — the ref Git will point at the commit under test. It is an ordinary ref, which means you can point it somewhere yourself, and that is how you check the script before trusting it. `git update-ref BISECT_HEAD main` and the script says 1, the tip has the key. At `v1`, spelled `v1^{commit}` because an annotated tag is not a commit, it says 0. At `32ec157 drop the old limits file` — in the window between the old file being deleted and the new one being added — it says 125.

That middle case is worth looking at directly. `git ls-tree BISECT_HEAD` shows the whole top level of that commit: a readme and a notes directory, no config anywhere. And `git show BISECT_HEAD:conf/limits.yml` refuses with a message that is unusually helpful about what just happened — `path 'conf/limits.yml' exists on disk, but not in 'BISECT_HEAD'`. On disk, yes; in the commit, no. That sentence is the whole lesson in eleven words.

`git update-ref -d BISECT_HEAD` deletes the ref again, and `git rev-parse BISECT_HEAD` goes back to failing. The reading tools here are the ones [[index-and-tree-plumbing]] covers in full; a bisect predicate is one of the places they earn their keep.

## What a no-checkout session looks like

```console runnable
$ git bisect start --no-checkout main v1
Bisecting: 7 revisions left to test after this (roughly 3 steps)
[a8b961471edb0d4efb784299a24d1dce93a5db77] a fourth note

$ git rev-parse HEAD BISECT_HEAD
1960f67eb4ddc39c87bb92e117b368afed124e83
a8b961471edb0d4efb784299a24d1dce93a5db77

$ git status --short
 M conf/limits.yml

$ git for-each-ref "refs/bisect/*"
1960f67eb4ddc39c87bb92e117b368afed124e83 commit	refs/bisect/bad
8c59736591b03b38360394f25945072d5b590fa2 commit	refs/bisect/good-8c59736591b03b38360394f25945072d5b590fa2

$ ls .git/BISECT_HEAD .git/BISECT_START
.git/BISECT_HEAD
.git/BISECT_START

$ git bisect good
Bisecting: 3 revisions left to test after this (roughly 2 steps)
[3530be7729d726eb7021396c57a26747188c5d1c] a sixth note

$ git show -s --format="%h %s" BISECT_HEAD
3530be7 a sixth note

$ git bisect bad
Bisecting: 1 revision left to test after this (roughly 1 step)
[bdf539e6480a99b491e443cd55256ceece5a91a5] a fifth note

$ git bisect log | tail -4
# good: [a8b961471edb0d4efb784299a24d1dce93a5db77] a fourth note
git bisect good a8b961471edb0d4efb784299a24d1dce93a5db77
# bad: [3530be7729d726eb7021396c57a26747188c5d1c] a sixth note
git bisect bad 3530be7729d726eb7021396c57a26747188c5d1c

$ git bisect reset
```

`git bisect start --no-checkout main v1` prints the same first line as any other session — seven revisions left, roughly three steps — and then stops being like any other session.

`HEAD` is still the tip of `main`. `BISECT_HEAD` is the commit to test. `git status` is unchanged, uncommitted edit and all. The working tree has not been touched and will not be.

The state is all in refs, and you can read it: `refs/bisect/bad` holds the bad end, and there is one `refs/bisect/good-<oid>` ref per good commit you have marked — a naming scheme that exists so a session can have several good ends, and the one the manual's own example globs over. Alongside them, `.git/BISECT_HEAD` and `.git/BISECT_START` are the plain files that make the session survive a closed terminal. This is the same "state is refs and files in `.git`" pattern [[refs-and-storage]] describes for everything else Git keeps.

Marking works exactly as usual. `git bisect good` with no argument marks the commit under test — which is now `BISECT_HEAD` rather than `HEAD` — and moves the ref to the next candidate. The log records full object ids, same as ever, so a `--no-checkout` session replays like any other.

## Running it

```console runnable
$ git bisect start --no-checkout main v1
Bisecting: 7 revisions left to test after this (roughly 3 steps)
[a8b961471edb0d4efb784299a24d1dce93a5db77] a fourth note

$ git bisect run sh ../look.sh
running 'sh' '../look.sh'
Bisecting: 3 revisions left to test after this (roughly 2 steps)
[3530be7729d726eb7021396c57a26747188c5d1c] a sixth note
running 'sh' '../look.sh'
Bisecting: 1 revision left to test after this (roughly 1 step)
[bdf539e6480a99b491e443cd55256ceece5a91a5] a fifth note
running 'sh' '../look.sh'
Bisecting: 0 revisions left to test after this (roughly 0 steps)
[4735a74ff1395c53d9ba2d289bc9647c72853ef8] add retries to the limits
running 'sh' '../look.sh'
4735a74ff1395c53d9ba2d289bc9647c72853ef8 is the first bad commit
commit 4735a74ff1395c53d9ba2d289bc9647c72853ef8
Author: J Lerner <jl@example.invalid>
Date:   Sat Apr 11 09:00:00 2026 +0000

    add retries to the limits

 conf/limits.yml | 1 +
 1 file changed, 1 insertion(+)
bisect found first bad commit

$ git status --short; git rev-parse --abbrev-ref HEAD
 M conf/limits.yml
main

$ git bisect reset; git status --short
 M conf/limits.yml
```

Four tests, no checkouts, and `4735a74 add retries to the limits` is the answer.

Afterwards, `git status` still shows the same one modified file and `git rev-parse --abbrev-ref HEAD` still says `main`. There was never a detached HEAD, so `git bisect reset` has nothing to put back — it deletes the refs and the `BISECT_*` files and stops. The uncommitted work has sat there, untouched, through a four-step binary search of sixteen commits.

This is also the reason `--no-checkout` is worth knowing in a repository with no uncommitted work at all. A checkout of a large tree is not free: it writes files, invalidates build caches, wakes up file watchers, and takes long enough to notice when the tree is big. If the predicate only reads objects, the fastest bisect is one that never writes a file — which is the same economy [[sparse-and-partial]] is built around.

## The script that reads the wrong tree

```console runnable
$ cat ../wrong.sh
grep -q '^retries:' conf/limits.yml && exit 1
exit 0

$ git bisect start --no-checkout main v1 > /dev/null; git bisect run sh ../wrong.sh
running 'sh' '../wrong.sh'
Bisecting: 3 revisions left to test after this (roughly 2 steps)
[32ec157a37d590d3b05d9da186835ded5a26d39c] drop the old limits file
running 'sh' '../wrong.sh'
Bisecting: 1 revision left to test after this (roughly 1 step)
[6608863e65332a8a5dc4afa97684ae60f904f2b3] raise the timeout
running 'sh' '../wrong.sh'
Bisecting: 0 revisions left to test after this (roughly 0 steps)
[af2153a7eea876ab33729c1e695798a6e5d364d8] a note
running 'sh' '../wrong.sh'
af2153a7eea876ab33729c1e695798a6e5d364d8 is the first bad commit
commit af2153a7eea876ab33729c1e695798a6e5d364d8
Author: J Lerner <jl@example.invalid>
Date:   Fri Apr 3 09:00:00 2026 +0000

    a note

 notes/todo.md | 1 +
 1 file changed, 1 insertion(+)
 create mode 100644 notes/todo.md
bisect found first bad commit

$ git bisect reset
```

Here is the failure mode that comes with the flag, and it is quiet.

This script greps `conf/limits.yml` — the file on disk. Under `--no-checkout` that file never changes, so the script does not test the commit under test. It tests the same working tree four times, and because that tree happens to contain the uncommitted `retries` key, it answers "bad" every time. Everything is bad, so the first bad commit must be the earliest one in the range, and the run announces `af2153a a note` with a diffstat showing one line added to `notes/todo.md`.

Nothing about that output looks wrong. There is no warning, no error, no clue — the same shape of lie as the always-passing script in [[testing-in-pipelines]], arrived at from the other direction. Note that it even marked `drop the old limits file` as bad, the one commit the honest predicate calls untestable.

The defence is the one from the previous lesson, with one addition: point `BISECT_HEAD` at a commit you know and run the script, and check that it answers differently at the two ends. A predicate that gives the same answer everywhere cannot find anything.

## Bare repositories assume it

```console runnable
$ cd ..; git clone -q --bare yard yard.git; cd yard.git; git config get core.bare
true

$ git bisect start main v1
Bisecting: 7 revisions left to test after this (roughly 3 steps)
[a8b961471edb0d4efb784299a24d1dce93a5db77] a fourth note

$ git rev-parse BISECT_HEAD
a8b961471edb0d4efb784299a24d1dce93a5db77

$ git bisect run sh ../look.sh | grep -E "running|is the first bad commit"
running 'sh' '../look.sh'
running 'sh' '../look.sh'
running 'sh' '../look.sh'
running 'sh' '../look.sh'
4735a74ff1395c53d9ba2d289bc9647c72853ef8 is the first bad commit

$ git bisect reset

$ cd ..; rm -rf yard.git; cd yard; ls ..
look.sh
wrong.sh
yard
```

A bare repository has no working tree to check out, so there is nothing to opt out of: `--no-checkout` is assumed, and `git bisect start main v1` behaves as though you had passed it. `BISECT_HEAD` is set, the same object-reading script works unchanged, and the search finds the same commit in the same four steps.

That makes a bare clone a reasonable place to run a long search that nobody should be watching — on a server, in a job, beside a mirror — as long as the predicate is honest about reading objects. And it explains why the manual's example of searching a damaged repository uses `--no-checkout`: a repository whose objects you are not sure about is exactly the one you do not want to try to check out.

## What the manual says

```console runnable
$ MANWIDTH=78 git help bisect 2>/dev/null | col -bx | sed -n "/^       --no-checkout/,+9p"
       --no-checkout
           Do not checkout the new working tree at each iteration of the
           bisection process. Instead just update the reference named
           BISECT_HEAD to make it point to the commit that should be tested.

           This option may be useful when the test you would perform in each
           step does not require a checked out tree.

           If the repository is bare, --no-checkout is assumed.


$ MANWIDTH=78 git help bisect 2>/dev/null | col -bx | sed -n "/^       o   Locate a good region/,+13p"
       o   Locate a good region of the object graph in a damaged repository

               $ git bisect start HEAD <known-good-commit> [ <boundary-commit> ... ] --no-checkout
               $ git bisect run sh -c '
                       GOOD=$(git for-each-ref "--format=%(objectname)" refs/bisect/good-*) &&
                       git rev-list --objects BISECT_HEAD --not $GOOD >tmp.$$ &&
                       git pack-objects --stdout >/dev/null <tmp.$$
                       rc=$?
                       rm -f tmp.$$
                       test $rc = 0'

               $ git bisect reset                   # quit the bisect session

           In this case, when git bisect run finishes, bisect/bad will refer

$ MANWIDTH=78 git help bisect 2>/dev/null | col -bx | sed -n "/^           In this case, when git bisect run finishes/,+3p"
           In this case, when git bisect run finishes, bisect/bad will refer
           to a commit that has at least one parent whose reachable graph is
           fully traversable in the sense required by git pack objects.
```

The option is four sentences. Do not check out the new working tree at each iteration; instead just update the reference named `BISECT_HEAD` to make it point to the commit that should be tested. Useful when the test you would perform in each step does not require a checked out tree. And: if the repository is bare, `--no-checkout` is assumed.

The example underneath it is the most interesting use of bisect in the manual and has nothing to do with regressions. To locate a good region of the object graph in a damaged repository, you bisect with a run script that asks `git rev-list --objects BISECT_HEAD --not $GOOD` for everything reachable from the commit under test but not from the known-good ends, and feeds that list to `git pack-objects`. If packing succeeds the region is traversable; if it fails, something in there is corrupt. `GOOD` comes from `git for-each-ref "--format=%(objectname)" refs/bisect/good-*`, which is the session's own state being read back by the script that is driving it.

When the run finishes, `bisect/bad` refers to a commit with at least one parent whose reachable graph is fully traversable — in other words, the boundary of the damage. That is a search over the object graph rather than over behaviour, and the only reason it is possible is that the test never needs a checkout. [[maintenance-and-integrity]] covers what to do once you have found that boundary.

The next lesson leaves bisect behind and looks at the other half of automating Git: reading its output from a script without the output lying to you, with `-z` separators, porcelain formats and filenames that contain newlines.

```task
id: bwc-why-it-will-not-start
title: Find out why the search will not start, then start it anyway
goal: |
  `~/lab/debugging-and-automation/dirty` holds `yard`, the atlas service: a tag `v1`, sixteen commits since, and an uncommitted edit sitting in `conf/limits.yml`.

  First try to start an ordinary bisect over `v1..main` and keep the line that explains why it does not work. Then start the same search with the option that moves a ref instead of the working tree, look at what it did, and end the session.

  Write four files in the lab directory:

  - `refused.txt`: the line beginning `error:` that the ordinary start prints;
  - `heads.txt`: the full object ids of `HEAD` and of the commit under test, in that order, both on one line;
  - `tree.txt`: what `git status --porcelain` prints while the session is open, on one line;
  - `state.txt`: the line `git bisect log` prints once the session has been ended.
hints:
  - 'The failed start prints its complaint on standard error, after a line on standard output, so pick the line out rather than taking the first one.'
  - '`git bisect start --no-checkout ...` points a ref called `BISECT_HEAD` at the commit to test and leaves the tree alone.'
  - '`git rev-parse` takes more than one revision at a time, and `xargs` puts the answers on one line.'
  - 'Once a session is over, `git bisect log` has nothing to print and says so on standard error.'
checks:
  - name: The checkout is what stops it
    run: "cd /home/learner/lab/debugging-and-automation/dirty && cat refused.txt"
    expect: "error: Your local changes to the following files would be overwritten by checkout:"
  - name: HEAD stays at the tip while another ref does the walking
    run: "cd /home/learner/lab/debugging-and-automation/dirty && cat heads.txt"
    expect: "1960f67eb4ddc39c87bb92e117b368afed124e83 a8b961471edb0d4efb784299a24d1dce93a5db77"
  - name: And the uncommitted work is still sitting there
    run: "cd /home/learner/lab/debugging-and-automation/dirty && cat tree.txt"
    expect: "M conf/limits.yml"
  - name: The session was ended
    run: "cd /home/learner/lab/debugging-and-automation/dirty && cat state.txt"
    expect: "error: We are not bisecting."
setup: |
  LIMITS_DIR=/home/learner/lab/debugging-and-automation/dirty
  @include shared/limits-start.sh
solution: |
  cd ~/lab/debugging-and-automation/dirty/yard
  git bisect start main v1 2>&1 | grep "^error:" > ../refused.txt
  git bisect start --no-checkout main v1
  git rev-parse HEAD BISECT_HEAD | xargs > ../heads.txt
  git status --porcelain | xargs > ../tree.txt
  git bisect reset
  git bisect log 2>&1 | head -1 > ../state.txt
```

```task
id: bwc-read-the-commit-not-the-tree
title: Write a test that reads the commit, and check it by hand
goal: |
  `~/lab/debugging-and-automation/probe` holds the same project. The `retries` key you are looking for lives in `conf/limits.yml` — but only since the config moved into `conf/`, and there is a commit in between where the old `limits.yml` has been deleted and the new one does not exist yet.

  Write a run script called `look.sh` in the lab directory that never touches the working tree. It should read `conf/limits.yml` at `BISECT_HEAD`, exit 1 when that file contains a line beginning `retries:` and 0 when it does not; fall back to the old top-level `limits.yml` and call that 0 when only the old file is there; and exit 125 when neither path exists at that commit.

  Then check it at three commits by pointing `BISECT_HEAD` at each in turn, with no bisect session running at all.

  Write four files in the lab directory:

  - `codes.txt`: the script's exit status at `main`, at `v1` and at `32ec157`, in that order, all on one line;
  - `top.txt`: the names at the top level of commit `32ec157`, on one line;
  - `why.txt`: what `git show BISECT_HEAD:conf/limits.yml` prints while `BISECT_HEAD` is that commit;
  - `gone.txt`: the exit status of `git rev-parse --verify --quiet BISECT_HEAD` once you have deleted the ref again.
hints:
  - '`git cat-file -e <rev>:<path>` answers only with its exit status, and `git show <rev>:<path>` prints the file as it was at that commit.'
  - '`BISECT_HEAD` is an ordinary ref: `git update-ref BISECT_HEAD <commit>` points it anywhere you like, and `git update-ref -d BISECT_HEAD` removes it.'
  - 'An annotated tag is not a commit, so point the ref at `v1^{commit}` rather than at `v1`.'
  - '`git ls-tree --name-only BISECT_HEAD` lists the top level of that commit.'
  - 'Collect the three statuses as you go and put them on one line with `xargs`.'
checks:
  - name: The script answers new, old and untestable
    run: "cd /home/learner/lab/debugging-and-automation/probe && cat codes.txt"
    expect: "1 0 125"
  - name: That middle commit has no config at all
    run: "cd /home/learner/lab/debugging-and-automation/probe && cat top.txt"
    expect: "README.md notes"
  - name: And Git says exactly what the difference is
    run: "cd /home/learner/lab/debugging-and-automation/probe && cat why.txt"
    expect: "fatal: path 'conf/limits.yml' exists on disk, but not in 'BISECT_HEAD'"
  - name: The ref is gone again afterwards
    run: "cd /home/learner/lab/debugging-and-automation/probe && cat gone.txt"
    expect: "1"
setup: |
  LIMITS_DIR=/home/learner/lab/debugging-and-automation/probe
  @include shared/limits-start.sh
solution: |
  cd ~/lab/debugging-and-automation/probe
  printf '%s\n' "if git cat-file -e BISECT_HEAD:conf/limits.yml 2>/dev/null; then" "  git show BISECT_HEAD:conf/limits.yml | grep -q '^retries:' && exit 1" "  exit 0" "fi" "git cat-file -e BISECT_HEAD:limits.yml 2>/dev/null && exit 0" "exit 125" > look.sh
  cd yard
  git update-ref BISECT_HEAD main
  sh ../look.sh; A=$?
  git update-ref BISECT_HEAD "v1^{commit}"
  sh ../look.sh; B=$?
  git update-ref BISECT_HEAD 32ec157
  sh ../look.sh; C=$?
  printf '%s %s %s\n' "$A" "$B" "$C" > ../codes.txt
  git ls-tree --name-only BISECT_HEAD | xargs > ../top.txt
  git show BISECT_HEAD:conf/limits.yml 2>&1 | head -1 > ../why.txt
  git update-ref -d BISECT_HEAD
  git rev-parse --verify --quiet BISECT_HEAD
  printf '%s\n' "$?" > ../gone.txt
```

```task
id: bwc-run-it-without-moving
title: Run the whole search without writing a file
goal: |
  `~/lab/debugging-and-automation/refs` holds the same project.

  Write the same object-reading `look.sh` in the lab directory, start a `--no-checkout` session over `v1..main`, record what the session put in `refs/bisect` before you run anything, then let the script drive the whole search with its output kept in a file.

  Write four files in the lab directory:

  - `refs.txt`: the names of the refs under `refs/bisect` just after the session starts, on one line;
  - `found.txt`: the full object id the run names;
  - `tests.txt`: how many times the script ran;
  - `same.txt`: the branch you are on and what `git status --porcelain` prints once the run has finished, all on one line.
hints:
  - 'Record the refs before the run: every answer the run gives adds another one.'
  - '`git for-each-ref --format=%(refname) "refs/bisect/*"` lists them, and the good end is named after its own object id.'
  - 'Nothing is ever checked out, so the commit the run found is not where HEAD is — take the id from the line of the log that names the first bad commit.'
  - 'Count the runs with a pipeline over the log ending in `wc -l`.'
checks:
  - name: The session is two refs, one per end
    run: "cd /home/learner/lab/debugging-and-automation/refs && cat refs.txt"
    expect: "refs/bisect/bad refs/bisect/good-8c59736591b03b38360394f25945072d5b590fa2"
  - name: It finds the commit that added the key
    run: "cd /home/learner/lab/debugging-and-automation/refs && cat found.txt"
    expect: "4735a74ff1395c53d9ba2d289bc9647c72853ef8"
  - name: In four tests
    run: "cd /home/learner/lab/debugging-and-automation/refs && cat tests.txt"
    expect: "4"
  - name: And the working tree never moved
    run: "cd /home/learner/lab/debugging-and-automation/refs && cat same.txt"
    expect: "main M conf/limits.yml"
setup: |
  LIMITS_DIR=/home/learner/lab/debugging-and-automation/refs
  @include shared/limits-start.sh
solution: |
  cd ~/lab/debugging-and-automation/refs
  printf '%s\n' "if git cat-file -e BISECT_HEAD:conf/limits.yml 2>/dev/null; then" "  git show BISECT_HEAD:conf/limits.yml | grep -q '^retries:' && exit 1" "  exit 0" "fi" "git cat-file -e BISECT_HEAD:limits.yml 2>/dev/null && exit 0" "exit 125" > look.sh
  cd yard
  git bisect start --no-checkout main v1
  git for-each-ref --format="%(refname)" "refs/bisect/*" | xargs > ../refs.txt
  git bisect run sh ../look.sh > ../run.log 2>&1
  grep "is the first bad commit" ../run.log | awk '{print $1}' > ../found.txt
  grep running ../run.log | wc -l > ../tests.txt
  { git rev-parse --abbrev-ref HEAD; git status --porcelain; } | xargs > ../same.txt
  git bisect reset
```

```task
id: bwc-the-script-that-lies
title: Watch a script read the wrong tree, then run it where there is none
goal: |
  `~/lab/debugging-and-automation/lies` holds the same project, uncommitted edit and all.

  Two runs here. First, write `wrong.sh` in the lab directory: a two-line script that greps `conf/limits.yml` — the file on disk — for a line beginning `retries:`, exits 1 when it finds one and 0 otherwise. Drive a `--no-checkout` search over `v1..main` with it and see what it concludes.

  Then write the object-reading `look.sh` as well, make a bare clone of `yard` called `yard.git` in the lab directory, and run the same search inside the clone with no `--no-checkout` option at all.

  Write four files in the lab directory:

  - `named.txt`: the full object id the first run announces;
  - `ran.txt`: how many times `wrong.sh` ran;
  - `flag.txt`: the full object id of `BISECT_HEAD` in the bare clone just after its session starts, with no option passed;
  - `bare.txt`: the full object id the run inside the bare clone announces.
hints:
  - 'Under `--no-checkout` the working tree never changes, so a script that reads it gives the same answer at every commit.'
  - 'Keep each run''s output in its own file; neither run leaves HEAD at the commit it found.'
  - '`git clone --bare <repo> <dir>` makes a repository with no working tree.'
  - 'A bare repository has nothing to check out, so Git does the no-checkout thing without being asked.'
  - 'Remember to end both sessions.'
checks:
  - name: Reading the wrong tree accuses the wrong commit
    run: "cd /home/learner/lab/debugging-and-automation/lies && cat named.txt"
    expect: "af2153a7eea876ab33729c1e695798a6e5d364d8"
  - name: And it looked just as busy doing it
    run: "cd /home/learner/lab/debugging-and-automation/lies && cat ran.txt"
    expect: "4"
  - name: The bare clone sets the ref on its own
    run: "cd /home/learner/lab/debugging-and-automation/lies && cat flag.txt"
    expect: "a8b961471edb0d4efb784299a24d1dce93a5db77"
  - name: And reaches the right commit there
    run: "cd /home/learner/lab/debugging-and-automation/lies && cat bare.txt"
    expect: "4735a74ff1395c53d9ba2d289bc9647c72853ef8"
setup: |
  LIMITS_DIR=/home/learner/lab/debugging-and-automation/lies
  @include shared/limits-start.sh
solution: |
  cd ~/lab/debugging-and-automation/lies
  printf '%s\n' "grep -q '^retries:' conf/limits.yml && exit 1" "exit 0" > wrong.sh
  printf '%s\n' "if git cat-file -e BISECT_HEAD:conf/limits.yml 2>/dev/null; then" "  git show BISECT_HEAD:conf/limits.yml | grep -q '^retries:' && exit 1" "  exit 0" "fi" "git cat-file -e BISECT_HEAD:limits.yml 2>/dev/null && exit 0" "exit 125" > look.sh
  cd yard
  git bisect start --no-checkout main v1
  git bisect run sh ../wrong.sh > ../wrong.log 2>&1
  git bisect reset
  grep "is the first bad commit" ../wrong.log | awk '{print $1}' > ../named.txt
  grep running ../wrong.log | wc -l > ../ran.txt
  cd ..
  git clone -q --bare yard yard.git
  cd yard.git
  git bisect start main v1
  git rev-parse BISECT_HEAD > ../flag.txt
  git bisect run sh ../look.sh > ../bare.log 2>&1
  git bisect reset
  grep "is the first bad commit" ../bare.log | awk '{print $1}' > ../bare.txt
```

```quiz
id: bwc-what-no-checkout-moves
question: "With `git bisect start --no-checkout`, what points at the commit being tested, and where is `HEAD`?"
options:
  - id: a
    text: "A ref called `BISECT_HEAD` points at it; `HEAD` stays on the branch you started from and the working tree is never written"
    correct: true
  - id: b
    text: "`HEAD` still moves to each commit, but the working tree is left stale so that nothing on disk changes"
  - id: c
    text: "`BISECT_HEAD` and `HEAD` both move, and only the index is left alone"
  - id: d
    text: "Nothing points at it; the commit is passed to the run script as an argument"
explanation: |
  The option's whole effect is a substitution: instead of checking out the next candidate, Git updates a reference named `BISECT_HEAD` to point at it. `HEAD` does not move, the index does not move, no file is written, and `git status` reads the same before, during and after. That has two consequences worth keeping together in your head. A session can run in a repository whose working tree has uncommitted changes that an ordinary bisect's first checkout would refuse to overwrite — and the test has to go and read `BISECT_HEAD` itself, because nothing else will tell it which commit it is supposed to be judging.
```

```quiz
id: bwc-the-predicate-must-read-objects
question: "Under `--no-checkout`, a run script greps a file in the working tree. What happens?"
options:
  - id: a
    text: "It gives the same answer at every step, so every commit is marked the same way and the run reports a commit at one end of the range with no sign anything went wrong"
    correct: true
  - id: b
    text: "Git notices the script never read `BISECT_HEAD` and aborts the run with an error"
  - id: c
    text: "The script reads the commit under test anyway, because Git redirects file reads during a bisect"
  - id: d
    text: "The run works, but takes one extra step per commit to re-read the tree"
explanation: |
  Nothing in Git connects a run script to the commit it is meant to test except the ref. Under `--no-checkout` the working tree is a constant, so a script that reads it computes the same answer every time — and a constant answer is not an error, it is a verdict. All good gives you the tip; all bad gives you the oldest commit in the range; either way the report looks exactly like a successful search. The defence is cheap and specific to this flag: point `BISECT_HEAD` at a commit yourself with `git update-ref`, run the script, and check it answers differently at the two ends before you hand it to `git bisect run`.
```

```quiz
id: bwc-where-the-session-lives
question: "During a bisect, what do `refs/bisect/bad` and `refs/bisect/good-<oid>` hold, and why is the good one named after an object id?"
options:
  - id: a
    text: "The ends of the search as ordinary refs, with one `good-*` ref per good commit, because a session can have several good ends"
    correct: true
  - id: b
    text: "A log of every commit tested so far, one ref per step, in the order they were tested"
  - id: c
    text: "The two commits Git is about to test next, pre-computed so that the next step is instant"
  - id: d
    text: "Backups of the branch tips, so that `git bisect reset` can restore them"
explanation: |
  A bisect session is state in the repository, not state in your shell: two kinds of ref under `refs/bisect`, plus `.git/BISECT_START`, `.git/BISECT_LOG` and friends, which is why it survives closing the terminal and why `git bisect log` can reconstruct the whole thing. `bad` is a single ref because there is one bad end, while every commit you mark good gets its own `good-<oid>` ref — `git bisect start <bad> <good> <good> <good>` is legal, and the search starts from the youngest of them. Scripts can read all of it: the manual's damaged-repository example collects the good ends with `git for-each-ref "--format=%(objectname)" refs/bisect/good-*` from inside the run script itself.
```

```quiz
id: bwc-when-to-reach-for-it
question: "Which of these is NOT a reason to prefer `--no-checkout`?"
options:
  - id: a
    text: "The test needs to compile the project, so skipping the checkout saves the build"
    correct: true
  - id: b
    text: "The working tree has uncommitted changes the first checkout would refuse to overwrite"
  - id: c
    text: "The question can be answered by reading one file out of the object store"
  - id: d
    text: "The repository is bare, so there is no working tree to check out in the first place"
explanation: |
  The option removes the checkout, not the test. If the test compiles the project, it needs files on disk, and `--no-checkout` leaves those files showing whatever commit you happened to be on — so the build either measures the wrong tree or fails outright. The flag is for predicates that answer from the object graph: does this path exist here, does this file contain this line, does this region of the graph pack cleanly. When the predicate is that shape, the win is real — nothing is written, nothing invalidates a build cache, uncommitted work stays put, and a bare repository can run the search at all. A bare repository assumes the option for exactly that reason: there is no tree, so there is nothing to check out.
```
