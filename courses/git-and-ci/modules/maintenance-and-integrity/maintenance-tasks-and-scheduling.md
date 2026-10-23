---
id: maintenance-tasks-and-scheduling
title: "Maintenance tasks and scheduling"
summary: "`git maintenance` is the front end for everything the last module built by hand: commit-graphs, loose-object packing, incremental repacking and ref packing, each a named task with its own cadence. This lesson runs the tasks one at a time on a repository built to need all of them, then registers and unregisters a repository for scheduled upkeep in a throwaway config file."
minutes: 90
objectives:
  - "Read a repository's state well enough to know which maintenance task has work to do"
  - "Run `git maintenance run --task=commit-graph` and recognise that it writes a split chain"
  - "Run `git maintenance run --task=loose-objects` twice and explain why one run is not enough"
  - "Run `git maintenance run --task=incremental-repack` twice and account for the pack count each time"
  - "Pack loose refs with `git maintenance run --task=pack-refs`, and see how an unknown task name is rejected"
  - "Quote the incremental strategy's cadence for each task and run a cadence with `--schedule`"
  - "Register and unregister a repository with `git maintenance register --config-file`"
  - "Name the three config keys registration writes and say which survive unregistering"
  - "Explain what `git maintenance start` installs, and why it fails in a container with no scheduler"
sources:
  - title: "git-maintenance(1)"
    url: https://git-scm.com/docs/git-maintenance
  - title: "git-gc(1)"
    url: https://git-scm.com/docs/git-gc
resources:
  - title: "git-commit-graph(1)"
    url: https://git-scm.com/docs/git-commit-graph
    kind: reference
    note: "The command behind the commit-graph task."
  - title: "git-multi-pack-index(1)"
    url: https://git-scm.com/docs/git-multi-pack-index
    kind: reference
    note: "The command behind the incremental-repack task."
---

## A repository that needs all of it

Maintenance is only interesting on a repository that has been used. This one has twelve loose objects left over from its newest commits, two packs from older ones, three loose refs and no acceleration files at all.

```console runnable
$ git count-objects -v
count: 12
size: 48
in-pack: 25
packs: 2
size-pack: 4
prune-packable: 0
garbage: 0
size-garbage: 0

$ find .git/objects/?? -type f | wc -l
12

$ find .git/refs -type f | sort
.git/refs/heads/main
.git/refs/heads/oven
.git/refs/heads/yard-keep

$ ls -A .git/objects/info; print "entries $?"
entries 0

$ cp -r ../yard ../spare; cp -r ../yard ../untouched
```

Twelve loose objects, twenty-five in two packs, three files under `.git/refs`, and `objects/info` empty — `ls -A` printing nothing with a status of 0 is an empty directory, not a missing one. The two copies made at the end are for the second half of the lesson, taken now while the repository is still untidy.

Every number above is work for a named task, and `git maintenance run --task=<name>` runs exactly one of them.

## The commit-graph task

```console runnable
$ git maintenance run --task=commit-graph; print "status $?"
status 0

$ ls .git/objects/info/commit-graphs
commit-graph-chain
graph-e0deab7a6cc1828f74398b9683d3065c1bc24bd2.graph

$ cat .git/objects/info/commit-graphs/commit-graph-chain
e0deab7a6cc1828f74398b9683d3065c1bc24bd2

$ git commit-graph verify; print "status $?"
status 0
```

A silent success, and the file does not land where [[packs-and-performance]] put it. The task writes `objects/info/commit-graphs/`: a chain file naming one layer, and the layer itself. It writes a split chain on purpose — a scheduled job must stay cheap on a repository that grows all day, so each run adds a layer rather than rewriting the whole graph, and `git commit-graph verify` reads the chain as one graph.

## The loose-objects task, which takes two runs

```console runnable
$ git maintenance run --task=loose-objects; print "status $?"
status 0

$ find .git/objects/?? -type f | wc -l
12

$ git count-objects -v | head -5
count: 12
size: 48
in-pack: 37
packs: 3
size-pack: 7
```

A pack appeared — three now instead of two, and in-pack went from twenty-five to thirty-seven — but the twelve loose files are all still there. Nothing is wrong: this task does its two jobs in one order. First it deletes loose objects that are already stored in a pack; then it writes a new pack from up to fifty thousand of the loose objects it found. On this run there was nothing to delete, because none of the loose objects were packed yet.

```console runnable
$ git maintenance run --task=loose-objects; print "status $?"
status 0

$ find .git/objects/?? -type f 2>/dev/null | wc -l
0

$ git count-objects -v | head -5
count: 0
size: 0
in-pack: 37
packs: 3
size-pack: 7
```

The second run deletes them, because now they are packed. Two runs to move an object out of the loose store, which is exactly the safety the design wants: a loose object is only ever deleted after a *previous* run has put a copy in a pack. Nothing is deleted in the same run that packed it.

## The incremental-repack task

```console runnable
$ git maintenance run --task=incremental-repack; print "status $?"
status 0

$ ls .git/objects/pack | grep -c "\.pack$"
4

$ ls .git/objects/pack | grep multi
multi-pack-index

$ git count-objects -v | head -5
count: 0
size: 0
in-pack: 62
packs: 4
size-pack: 11
```

Four packs where there were three, a multi-pack-index written, and in-pack reporting sixty-two entries for thirty-seven objects. This is the repack-without-deleting half of the pair from [[packs-and-performance]]: the task writes a multi-pack-index, repacks a batch into a new pack and repoints the index at it, leaving the superseded packs on disk for any reader that is still using them.

```console runnable
$ git maintenance run --task=incremental-repack; print "status $?"
status 0

$ ls .git/objects/pack | grep -c "\.pack$"
2

$ git count-objects -v | head -5
count: 0
size: 0
in-pack: 37
packs: 2
size-pack: 6

$ git multi-pack-index verify; print "status $?"
status 0
```

The second run expires them. Two packs, thirty-seven entries for thirty-seven objects, a verified index — and the order is the point. The task runs expire before repack, so the deletions it performs are always from the previous run's work, never from its own.

## Packing the refs, and getting a task name wrong

```console runnable
$ find .git/refs -type f | wc -l
3

$ git maintenance run --task=pack-refs; print "status $?"
status 0

$ find .git/refs -type f | wc -l
0

$ head -2 .git/packed-refs
# pack-refs with: peeled fully-peeled sorted 
bde4bc63f4c9422181eb2f08d3342a7d9061554e refs/heads/main

$ git maintenance run --task=bogus; print "status $?"
error: 'bogus' is not a valid task
status 129
```

Three loose refs become none, and the names move into `.git/packed-refs` with the header that [[refs-and-storage]] describes. The task list is fixed, so a typo is caught rather than ignored: an unknown name is an error and a usage status of 129, not a quiet no-op.

## Cadence

The tasks above all ran because they were asked for by name. A scheduled run asks for a cadence instead, and the strategy decides which tasks belong to it. The rest of this lesson works in the copies taken before any of that happened.

```console runnable
$ MANPAGER=cat MANWIDTH=80 git help maintenance | grep -A12 "incremental strategy uses the following"
           The incremental strategy uses the following schedule for each
           maintenance task:

           o   gc: disabled.

           o   commit-graph: hourly.

           o   prefetch: hourly.

           o   loose-objects: daily.

           o   incremental-repack: daily.


$ git -c maintenance.strategy=incremental maintenance run --schedule=hourly; print "status $?"
status 0

$ ls .git/objects/info
commit-graphs

$ git -c maintenance.strategy=incremental maintenance run --schedule=daily; print "status $?"
status 0

$ find .git/objects/?? -type f 2>/dev/null | wc -l
12

$ ls .git/objects/pack | grep -c "\.pack$"
4

$ find .git/refs -type f | wc -l
3

$ git -c maintenance.strategy=incremental maintenance run --schedule=weekly; print "status $?"
status 0

$ find .git/refs -type f | wc -l
0
```

The hourly run writes the commit-graph. The daily run does the loose-object pass and the incremental repack — twelve loose objects still there after it, because that was their first pass, and four packs. The weekly run packs the refs.

Two details worth keeping. A cadence includes everything more frequent than itself, which is why the weekly run also did the daily work. And the strategy had to be supplied: with no `maintenance.strategy` set, scheduled maintenance runs nothing at all, which is the safe default for a repository nobody has opted in.

## Registering a repository

Opting in is what `git maintenance register` does, and it writes to two places. Here it is pointed at a throwaway config file instead of the real one, so the state can be read and then removed.

```console runnable
$ git config --local --get-regexp "^maintenance"; print "status $?"
status 1

$ git maintenance register --config-file ./mconf; print "status $?"
status 0

$ head -1 ./mconf
[maintenance]

$ git config --file ./mconf --list --name-only
maintenance.repo

$ test "$(git config --file ./mconf --get maintenance.repo)" = "$PWD"; print "matches $?"
matches 0

$ git config --local --get-regexp "^maintenance"
maintenance.auto false
maintenance.strategy incremental

$ git maintenance unregister --config-file ./mconf; print "status $?"
status 0

$ wc -c < ./mconf
0

$ git config --local --get-regexp "^maintenance"
maintenance.auto false
maintenance.strategy incremental
```

Before registering, the repository has no `maintenance` config at all. Afterwards, three keys exist in two files:

- `maintenance.repo` in the config file given to `--config-file`: the list of repositories a scheduled run walks. Multi-valued, one line per repository, and the test confirms the path recorded is this one.
- `maintenance.auto = false` in the repository's own config: foreground maintenance is now off, because the schedule owns upkeep and an automatic `gc` in the middle of a commit would duplicate it.
- `maintenance.strategy = incremental` in the repository's own config: the cadence table from the previous section.

`git maintenance unregister` empties the config file — the repository is off the list — and leaves both local keys exactly as they were. The manual page says so for `maintenance.auto`, and it matters: a repository that has been registered and unregistered still has foreground maintenance disabled, and nothing will turn it back on but you.

## Starting a schedule

```console runnable
$ MANPAGER=cat MANWIDTH=80 git help maintenance | grep -A4 "scheduler=auto"
       --scheduler=auto|crontab|systemd-timer|launchctl|schtasks
           When combined with the start subcommand, specify the scheduler for
           running the hourly, daily and weekly executions of git maintenance
           run. Possible values for <scheduler> are auto, crontab (POSIX),
           systemd-timer (Linux), launchctl (macOS), and schtasks (Windows).

$ git config --local --get-regexp "^maintenance"; print "status $?"
status 1

$ git maintenance start --scheduler=systemd-timer; print "status $?"
fatal: systemctl scheduler is not available
status 128

$ git config --local --get-regexp "^maintenance"; print "status $?"
status 1

$ git maintenance stop; print "status $?"
status 0

$ git maintenance run --task=prefetch; print "status $?"
status 0

$ git maintenance run --auto; print "status $?"
status 0
```

`git maintenance start` is the registering above plus installing the thing that calls `git maintenance run --schedule=<cadence>` hourly, daily and weekly, using whichever scheduler the platform has: cron entries, a systemd user timer, a launchd plist or a Windows scheduled task. This container runs no init scheduler, so the systemd-timer attempt is refused with a fatal error and a status of 128.

That block is run in the second copy, the one nothing has touched, so the two config queries say something useful: no `maintenance` keys before the attempt, and none after it either. `start` checks for a usable scheduler before it registers anything, so a refusal leaves the repository exactly as it was — worth knowing, because the opposite would leave a half-configured repository behind on every machine where the scheduler is missing.

`git maintenance stop` succeeds anyway, because removing a schedule that is not there is not an error. The last two runs are the quiet ones: `--task=prefetch` has no remote to prefetch from, and `--auto` checks whether any task's threshold has been crossed and does nothing when none has. Both are successes, and in a scheduled job that is what most runs look like.

## Practice

```task
id: maint-the-commit-graph-task
title: Run the commit-graph task
goal: |
  Work in `~/lab/maintenance-and-integrity/tasks/yard`.

  Run the commit-graph maintenance task and record what it wrote. Write four files in the directory above the yard:

  - `../chain.txt`: the number of lines in `.git/objects/info/commit-graphs/commit-graph-chain`;
  - `../files.txt`: the number of files in `.git/objects/info/commit-graphs`;
  - `../single.txt`: `yes` if `.git/objects/info/commit-graph` exists, `no` if it does not;
  - `../verify.txt`: the exit status of `git commit-graph verify`.
hints:
  - 'The task is `git maintenance run --task=commit-graph`.'
  - 'A chain file names one layer per line.'
  - 'Use `test -f <path>` to decide between yes and no.'
checks:
  - name: One layer in the chain
    run: "cd /home/learner/lab/maintenance-and-integrity/tasks && cat chain.txt"
    expect: "1"
  - name: The chain and the layer
    run: "cd /home/learner/lab/maintenance-and-integrity/tasks && cat files.txt"
    expect: "2"
  - name: Not the single-file graph
    run: "cd /home/learner/lab/maintenance-and-integrity/tasks && cat single.txt"
    expect: "no"
  - name: And it verifies
    run: "cd /home/learner/lab/maintenance-and-integrity/tasks && cat verify.txt"
    expect: "0"
setup: |
  MAINT_DIR=/home/learner/lab/maintenance-and-integrity/tasks
  @include shared/maint-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/tasks/yard
  git maintenance run --task=commit-graph
  wc -l < .git/objects/info/commit-graphs/commit-graph-chain > ../chain.txt
  ls .git/objects/info/commit-graphs | wc -l > ../files.txt
  if test -f .git/objects/info/commit-graph; then echo yes > ../single.txt; else echo no > ../single.txt; fi
  git commit-graph verify
  echo $? > ../verify.txt
  cat ../chain.txt ../files.txt ../single.txt ../verify.txt
```

```task
id: maint-loose-objects-twice
title: Watch the loose-objects task take two runs
goal: |
  Work in `~/lab/maintenance-and-integrity/loose/yard`.

  Run the loose-objects task twice, recording the store between the runs. Write four files in the directory above the yard:

  - `../first.txt`: two lines after the first run - the number of loose object files, then the number of `.pack` files;
  - `../second.txt`: the same two lines after the second run;
  - `../count.txt`: the `count:` line of `git count-objects -v` at the end;
  - `../inpack.txt`: its `in-pack:` line at the end.
hints:
  - 'Loose objects are the files under the two-character directories: `find .git/objects/?? -type f`.'
  - 'After the second run those directories are gone, so send `find` errors to `/dev/null`.'
  - 'The task is `git maintenance run --task=loose-objects`.'
checks:
  - name: The first run packs but keeps
    run: "cd /home/learner/lab/maintenance-and-integrity/loose && cat first.txt"
    expect: |
      12
      3
  - name: The second run deletes
    run: "cd /home/learner/lab/maintenance-and-integrity/loose && cat second.txt"
    expect: |
      0
      3
  - name: No loose objects left
    run: "cd /home/learner/lab/maintenance-and-integrity/loose && cat count.txt"
    expect: "count: 0"
  - name: All thirty-seven packed
    run: "cd /home/learner/lab/maintenance-and-integrity/loose && cat inpack.txt"
    expect: "in-pack: 37"
setup: |
  MAINT_DIR=/home/learner/lab/maintenance-and-integrity/loose
  @include shared/maint-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/loose/yard
  git maintenance run --task=loose-objects
  find .git/objects/?? -type f 2>/dev/null | wc -l > ../first.txt
  ls .git/objects/pack | grep -c '\.pack$' >> ../first.txt
  git maintenance run --task=loose-objects
  find .git/objects/?? -type f 2>/dev/null | wc -l > ../second.txt
  ls .git/objects/pack | grep -c '\.pack$' >> ../second.txt
  git count-objects -v | grep '^count:' > ../count.txt
  git count-objects -v | grep '^in-pack:' > ../inpack.txt
  cat ../first.txt ../second.txt ../count.txt ../inpack.txt
```

```task
id: maint-incremental-repack-twice
title: Repack a batch, then expire it
goal: |
  Work in `~/lab/maintenance-and-integrity/repack/yard`.

  Tidy the loose objects away first - two runs of the loose-objects task - then run the incremental-repack task twice and account for the packs each time. Write four files in the directory above the yard:

  - `../one.txt`: two lines after the first run - the number of `.pack` files, then the `in-pack:` line of `git count-objects -v`;
  - `../two.txt`: the same two lines after the second run;
  - `../midx.txt`: the names in `.git/objects/pack` that contain `multi`;
  - `../verify.txt`: the exit status of `git multi-pack-index verify` at the end.
hints:
  - 'The task is `git maintenance run --task=incremental-repack`.'
  - 'It only selects a batch when there is enough to do, which is why the loose objects are packed first.'
  - 'The first repack run leaves every object in two packs at once; the second deletes the superseded ones.'
checks:
  - name: The first run duplicates
    run: "cd /home/learner/lab/maintenance-and-integrity/repack && cat one.txt"
    expect: |
      4
      in-pack: 62
  - name: The second run expires
    run: "cd /home/learner/lab/maintenance-and-integrity/repack && cat two.txt"
    expect: |
      2
      in-pack: 37
  - name: An index over them
    run: "cd /home/learner/lab/maintenance-and-integrity/repack && cat midx.txt"
    expect: "multi-pack-index"
  - name: Which verifies
    run: "cd /home/learner/lab/maintenance-and-integrity/repack && cat verify.txt"
    expect: "0"
setup: |
  MAINT_DIR=/home/learner/lab/maintenance-and-integrity/repack
  @include shared/maint-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/repack/yard
  git maintenance run --task=loose-objects
  git maintenance run --task=loose-objects
  git maintenance run --task=incremental-repack
  ls .git/objects/pack | grep -c '\.pack$' > ../one.txt
  git count-objects -v | grep '^in-pack:' >> ../one.txt
  git maintenance run --task=incremental-repack
  ls .git/objects/pack | grep -c '\.pack$' > ../two.txt
  git count-objects -v | grep '^in-pack:' >> ../two.txt
  ls .git/objects/pack | grep multi > ../midx.txt
  git multi-pack-index verify
  echo $? > ../verify.txt
  cat ../one.txt ../two.txt ../midx.txt ../verify.txt
```

```task
id: maint-register-and-schedule
title: Register a repository, then run a cadence
goal: |
  Work in `~/lab/maintenance-and-integrity/register/yard`.

  Register the repository in a throwaway config file called `mconf` inside the yard, read the state registration leaves, then unregister it and run the weekly cadence. Write four files in the directory above the yard:

  - `../keys.txt`: the names of the keys in `mconf` after registering;
  - `../local.txt`: the repository's own `maintenance` keys after unregistering, as `git config --local --get-regexp` prints them;
  - `../size.txt`: the size of `mconf` in bytes after unregistering;
  - `../refs.txt`: the number of files under `.git/refs` after a weekly run made with `maintenance.strategy` set to `incremental`.
hints:
  - '`git maintenance register --config-file ./mconf` and `git maintenance unregister --config-file ./mconf`.'
  - '`git config --file ./mconf --list --name-only` prints key names without values.'
  - 'Pass the strategy for one command only with `git -c maintenance.strategy=incremental maintenance run --schedule=weekly`.'
checks:
  - name: The repository list
    run: "cd /home/learner/lab/maintenance-and-integrity/register && cat keys.txt"
    expect: "maintenance.repo"
  - name: Two keys left behind
    run: "cd /home/learner/lab/maintenance-and-integrity/register && cat local.txt"
    expect: |
      maintenance.auto false
      maintenance.strategy incremental
  - name: And an empty config file
    run: "cd /home/learner/lab/maintenance-and-integrity/register && cat size.txt"
    expect: "0"
  - name: The weekly cadence packed the refs
    run: "cd /home/learner/lab/maintenance-and-integrity/register && cat refs.txt"
    expect: "0"
setup: |
  MAINT_DIR=/home/learner/lab/maintenance-and-integrity/register
  @include shared/maint-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/register/yard
  git maintenance register --config-file ./mconf
  git config --file ./mconf --list --name-only > ../keys.txt
  git maintenance unregister --config-file ./mconf
  git config --local --get-regexp '^maintenance' > ../local.txt
  wc -c < ./mconf > ../size.txt
  git -c maintenance.strategy=incremental maintenance run --schedule=weekly
  find .git/refs -type f | wc -l > ../refs.txt
  cat ../keys.txt ../local.txt ../size.txt ../refs.txt
```

## Check yourself

```quiz
id: maint-loose-two-runs
question: "`git maintenance run --task=loose-objects` has just run, and the twelve loose objects are still there — but there is a new pack. What happened?"
options:
  - id: a
    text: "The task packed them this run and deletes them on the next one, so that nothing is deleted in the run that packed it"
    correct: true
  - id: b
    text: "The task failed halfway; the exit status will be non-zero"
  - id: c
    text: "The objects are unreachable, so the task packed copies and left the originals for `git prune`"
  - id: d
    text: "The pack is unrelated: loose objects are only ever removed by `git gc`"
explanation: |
  The task does two things in a fixed order: first delete loose objects that a pack already holds, then pack up to fifty thousand of the loose objects that remain. On the first run there was nothing to delete, so it only packed. The second run finds those objects packed and deletes the loose copies. One run never deletes what it just wrote, which is what makes the task safe to schedule.
```

```quiz
id: maint-cadence-includes
question: "A scheduled weekly run executes, and the repository's loose objects get packed. The incremental strategy lists loose-objects as a daily task. Why did the weekly run do it?"
options:
  - id: a
    text: "A cadence includes every task scheduled more frequently than itself, so the weekly run does the daily and hourly work too"
    correct: true
  - id: b
    text: "Because the daily run had not happened yet, and Git queues missed runs"
  - id: c
    text: "Because loose-objects ignores the schedule and runs on every invocation"
  - id: d
    text: "It did not: the weekly run only packs refs, and something else packed the objects"
explanation: |
  `git maintenance run --schedule=weekly` runs the tasks due weekly and everything due more often, which is why a weekly run in the lesson packed the refs and also did the daily loose-object and incremental-repack passes. Nothing is queued or replayed; each run simply does the work its cadence covers.
```

```quiz
id: maint-register-keys
question: "You register a repository with `git maintenance register --config-file ./mconf`, then unregister it. What is left?"
options:
  - id: a
    text: "`mconf` is empty again, and the repository keeps `maintenance.auto = false` and `maintenance.strategy = incremental` in its own config"
    correct: true
  - id: b
    text: "Nothing at all: unregistering reverses everything registering did"
  - id: c
    text: "`mconf` keeps the repository path, since unregistering only stops the scheduler"
  - id: d
    text: "The repository keeps `maintenance.repo` and loses the strategy"
explanation: |
  Registration writes the repository path as `maintenance.repo` into the config file the scheduler reads, and writes `maintenance.auto = false` and `maintenance.strategy = incremental` into the repository's own config. Unregistering removes only the path. The two local keys stay, so a repository that was registered once has foreground maintenance disabled until somebody sets it back.
```

```quiz
id: maint-start-fails
question: "`git maintenance start --scheduler=systemd-timer` exits 128 with a fatal error about systemctl. What has it done to the repository?"
options:
  - id: a
    text: "Nothing — it looks for a usable scheduler before it registers anything, so an untouched repository still has no `maintenance` keys afterwards"
    correct: true
  - id: b
    text: "It registered the repository first, so the config keys are set even though no schedule exists"
  - id: c
    text: "It installed the timer files and only failed to enable them, so maintenance will start after a reboot"
  - id: d
    text: "It fell back to cron, which is why the error mentions a scheduler that is not available"
explanation: |
  `start` is `register` plus installing a platform schedule, and the scheduler check comes first: the lesson runs it in a copy with no `maintenance` config and the keys are still absent after the fatal error. That ordering is what keeps a machine without cron or systemd from collecting half-configured repositories. `git maintenance stop` is still safe to run, since removing a schedule that was never installed is not an error.
```
