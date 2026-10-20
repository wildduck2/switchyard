---
id: status-performance-and-fsmonitor
title: "Status performance and filesystem monitoring"
summary: "`git status` is the command you run most and the one that gets slow first. This lesson reads its machine-readable output, measures it with Trace2 counters rather than a stopwatch, turns on the untracked cache and watches the scan shrink from three thousand paths to forty-four, and then wires up a filesystem monitor hook on a platform where Git's own daemon refuses to run."
minutes: 85
objectives:
  - "Read `git status --porcelain=v2` field by field"
  - "Collect a Trace2 performance trace with `GIT_TRACE2_PERF` and `GIT_TRACE2_PERF_BRIEF`"
  - "Find the preload, refresh and read_directory regions in a trace"
  - "Test a filesystem with `git update-index --test-untracked-cache`"
  - "Turn the untracked cache on and measure what it saves"
  - "Tell the index flag from the `core.untrackedCache` setting"
  - "Read `fsmonitor--daemon not supported on this platform` for what it is"
  - "Install a `core.fsmonitor` hook and prove from a trace that Git ran it"
sources:
  - title: "git-status(1), porcelain format version 2"
    url: https://git-scm.com/docs/git-status#_porcelain_format_version_2
  - title: "Trace2 API documentation"
    url: https://git-scm.com/docs/api-trace2
  - title: "git-update-index(1), --untracked-cache and --fsmonitor"
    url: https://git-scm.com/docs/git-update-index
resources:
  - title: "githooks(5), fsmonitor-watchman"
    url: https://git-scm.com/docs/githooks#_fsmonitor_watchman
    kind: reference
    note: "The hook protocol the lesson's script implements, in its original form."
  - title: "git-fsmonitor--daemon(1)"
    url: https://git-scm.com/docs/git-fsmonitor--daemon
    kind: reference
    note: "Git's own monitor, for the platforms that have one."
---

## The command you run a hundred times a day

`git status` has to answer two questions: what has changed against the index, and what is in the working tree that Git has never seen. The first costs an `lstat` per tracked file. The second costs a walk of every directory that is not ignored.

On a repository of a few hundred files nobody notices. The lab for this lesson has three thousand.

```console runnable
$ cd ~/lab/monorepo-operations/status

$ ls
big
policy

$ cd big

$ git log --oneline
d209d1c book: three thousand files and a gate

$ git ls-files | wc -l
3002

$ ls | head -5
README.md
build
dir01
dir02
dir03

$ cat .gitignore
build/
```

Forty directories of seventy-five files each, a README, a `.gitignore`, and an ignored `build` directory that is not in the index at all.

## Reading status by machine

The short format is for people. `--porcelain=v2` is for programs, and it is also the best way to see exactly what Git decided.

```console runnable
$ echo "The gate code changes every spring." >> dir01/file001.txt

$ git add dir01/file001.txt

$ echo "The hose is on the south wall." >> dir01/file002.txt

$ echo "A note nobody has added." > dir03/scratch.md

$ git status --short --branch
## main
M  dir01/file001.txt
 M dir01/file002.txt
?? dir03/scratch.md

$ git status --porcelain=v2 --branch
# branch.oid d209d1ca6ac6e66fff9210eb25708a0cc5572faf
# branch.head main
1 M. N... 100644 100644 100644 341920d72e9e1ea3d81eab8956ace8100e201cb9 9593dbb4d1f0ff77993225c92dcfaf84cccd974a dir01/file001.txt
1 .M N... 100644 100644 100644 341920d72e9e1ea3d81eab8956ace8100e201cb9 341920d72e9e1ea3d81eab8956ace8100e201cb9 dir01/file002.txt
? dir03/scratch.md
```

The first two lines are headers, which is why they start with `#`: the commit HEAD points at, and the branch name. With an upstream there would be a `# branch.upstream` line and a `# branch.ab` line counting commits ahead and behind.

Then one line per path:

- `1` means an ordinary changed entry — `2` would be a rename or copy, `u` an unmerged path, `?` untracked and `!` ignored.
- `M.` and `.M` are the two status letters, staged first and unstaged second, in the same order as the short format. `M.` is staged and nothing else; `.M` is modified and not staged.
- `N...` is the submodule field: `N` for not a submodule.
- Then three file modes — HEAD, index, working tree — and two object names: the one in HEAD and the one in the index. The working tree's content has not been hashed, which is why there are three modes and only two hashes.
- Then the path.

Put the lab back the way it was before measuring anything.

```console runnable
$ git restore --staged dir01/file001.txt

$ git restore dir01/file001.txt dir01/file002.txt

$ rm dir03/scratch.md

$ git status --porcelain=v2 --branch
# branch.oid d209d1ca6ac6e66fff9210eb25708a0cc5572faf
# branch.head main
```

## Measuring, not guessing

A stopwatch on a repository this size tells you nothing: the whole command takes a few thousandths of a second, and the numbers move more between runs than between settings. What is stable is **how much work Git did**, and Git will tell you if you ask.

`GIT_TRACE2_PERF=1` turns on the performance trace. `GIT_TRACE2_PERF_BRIEF=1` drops the timestamp and the source file from each line, leaving the part worth reading.

```console runnable
$ GIT_TRACE2_PERF=1 GIT_TRACE2_PERF_BRIEF=1 git status --porcelain=v2 2>../trace-cold.txt >/dev/null

$ wc -l < ../trace-cold.txt
57

$ head -6 ../trace-cold.txt
d0 | main                     | version      |     |           |           |              | 2.53.0
d0 | main                     | start        |     |  0.000085 |           |              | git status --porcelain=v2
d0 | main                     | cmd_ancestry |     |           |           |              | ancestry:[zsh sh]
d0 | main                     | def_repo     | r1  |           |           |              | worktree:/home/learner/lab/monorepo-operations/status/big
d0 | main                     | cmd_name     |     |           |           |              | status (status)
d0 | main                     | region_enter | r1  |  0.000205 |           | index        | label:do_read_index .git/index
```

Fifty-seven lines for one `git status`. The header says the version, the command, what invoked it and which repository it is in.

The body is nested **regions**, each with an enter and a leave and the elapsed time in the second number column.

```console runnable
$ grep -E "label:(preload|refresh|untracked|read_directory)" ../trace-cold.txt
d0 | main                     | region_enter |     |  0.000318 |           | index        | label:preload
d0 | main                     | region_leave |     |  0.001539 |  0.001221 | index        | label:preload
d0 | main                     | region_enter |     |  0.001541 |           | index        | label:refresh
d0 | main                     | region_leave |     |  0.002198 |  0.000657 | index        | label:refresh
d0 | main                     | region_enter | r1  |  0.002381 |           | status       | label:untracked
d0 | main                     | region_enter | r1  |  0.002385 |           | dir          | ..label:read_directory
d0 | main                     | region_leave | r1  |  0.002777 |  0.000392 | dir          | ..label:read_directory
d0 | main                     | region_leave | r1  |  0.002779 |  0.000398 | status       | label:untracked
```

Three of them matter here: `preload` reads the index and stats the tracked files, in parallel; `refresh` checks the ones that looked suspicious; and inside `untracked` the `read_directory` region walks the working tree looking for files Git does not know about.

Between the regions sit **data** events — the counters.

```console runnable
$ grep -E "sum_lstat|read_directo|count/untracked" ../trace-cold.txt | sed -e "s/.*| //"
..preload/sum_lstat:3002
..refresh/sum_lstat:374
..label:read_directory
....path:
....directories-visited:41
....paths-visited:3044
..label:read_directory
count/untracked:0
```

`preload/sum_lstat:3002` is one stat per tracked file. `paths-visited:3044` is the directory walk looking at every tracked file again, plus the directories themselves. `count/untracked:0` is what it found. That second number is the one to attack: Git opened and read forty-one directories to learn nothing had changed.

## The untracked cache

Git can remember what each directory contained and when it was last modified, and skip reading a directory whose mtime has not moved. That only works if the filesystem is honest about directory mtimes, so there is a command to find out.

```console runnable
$ git update-index --test-untracked-cache
Testing mtime in '/home/learner/lab/monorepo-operations/status/big' ...... OK
```

Six dots, one per check. On a filesystem that updates a directory's mtime when a file is created or deleted — which is most of them, and this one — the answer is OK, and the cache is safe to use.

```console runnable
$ git update-index --untracked-cache

$ git status >/dev/null

$ git status >/dev/null

$ GIT_TRACE2_PERF=1 GIT_TRACE2_PERF_BRIEF=1 git status --porcelain=v2 2>../trace-warm.txt >/dev/null

$ grep -E "read_directo" ../trace-warm.txt | sed -e "s/.*| //"
..label:read_directory
....path:
....directories-visited:41
....paths-visited:44
....node-creation:0
....gitignore-invalidation:0
....directory-invalidation:1
....opendir:1
..label:read_directory
```

The first two runs populate the cache; the third shows what it bought. `paths-visited` falls from 3044 to 44, and the new counters say why: of forty-one directories visited, Git opened **one**. The rest answered from their recorded mtimes.

The cache will not trust a directory whose mtime is too close to the timestamp of the index it was recorded against — the same racy-timestamp caution Git uses for files — so in a tree that was created seconds ago the first few runs can still open everything. The numbers above come from a repository that has been sitting still while the earlier blocks of this lesson ran.

## Watching it invalidate

```console runnable
$ echo "A note nobody has added." > dir07/scratch.md

$ GIT_TRACE2_PERF=1 GIT_TRACE2_PERF_BRIEF=1 git status --porcelain=v2 2>../trace-dirty.txt >/dev/null

$ grep -E "read_directo|count/untracked" ../trace-dirty.txt | sed -e "s/.*| //"
..label:read_directory
....path:
....directories-visited:41
....paths-visited:120
....node-creation:0
....gitignore-invalidation:0
....directory-invalidation:2
....opendir:2
..label:read_directory
count/untracked:1

$ rm dir07/scratch.md
```

Writing one file in `dir07` changed that directory's mtime. The counters report `directory-invalidation:2` and `opendir:2` — the directory that changed and the root above it — and `count/untracked:1`, the file we just made. Nothing else was read.

## Two ways to turn it on

Notice that `core.untrackedCache` was never set: `git update-index --untracked-cache` writes an extension into the index, not a line into the configuration.

```console runnable
$ git config get core.untrackedCache

$ git update-index --no-untracked-cache

$ GIT_TRACE2_PERF=1 GIT_TRACE2_PERF_BRIEF=1 git status --porcelain=v2 2>../trace-off.txt >/dev/null

$ grep -E "read_directo" ../trace-off.txt | sed -e "s/.*| //"
..label:read_directory
....path:
....directories-visited:41
....paths-visited:3044
..label:read_directory

$ git config set core.untrackedCache true

$ git status >/dev/null

$ GIT_TRACE2_PERF=1 GIT_TRACE2_PERF_BRIEF=1 git status --porcelain=v2 2>../trace-back.txt >/dev/null

$ grep -E "opendir|directories-visited" ../trace-back.txt | sed -e "s/.*| //"
....directories-visited:41
....opendir:2
```

With the extension removed, the walk is back to 3044 paths. Setting `core.untrackedCache=true` puts it back on the next `git status`, and this time it survives: the configuration is what re-creates the extension whenever the index is rewritten. The index flag is for trying it; the setting is for keeping it.

## A monitor Git cannot run here

The untracked cache saves the directory walk. The other half — the `lstat` per tracked file — needs something watching the filesystem and telling Git which files changed. Git ships such a thing.

```console runnable
$ git fsmonitor--daemon status
fatal: fsmonitor--daemon not supported on this platform

$ git config set core.fsmonitor true

$ git status --short --branch
## main

$ GIT_TRACE2_PERF=1 GIT_TRACE2_PERF_BRIEF=1 git status --porcelain=v2 2>../trace-fsm.txt >/dev/null

$ grep -c -i fsmonitor ../trace-fsm.txt
2

$ grep -i fsmonitor ../trace-fsm.txt | sed -e "s/.*| //"
label:apply_results
label:apply_results

$ git config unset core.fsmonitor
```

`git fsmonitor--daemon` is built for Windows and macOS. On this Linux container it refuses, and it is the daemon refusing, not the repository being wrong.

Setting `core.fsmonitor=true` — the setting that asks for the built-in daemon — is accepted without complaint, and then does nothing at all: two lines in the trace, both of them Git applying an empty result. No daemon was started and no query was made. This is the thing to check when a setting that should have helped did not: the trace says whether the work happened, and the configuration only says whether it was asked for.

## A monitor you provide yourself

The older interface is a hook, and it is still supported: `core.fsmonitor` set to a path instead of `true`. The lab has one.

```console runnable
$ cat ../policy/fsmonitor-all
#!/bin/sh
# A filesystem monitor that knows nothing, in the shape Git expects.
# Git runs this hook as: <hook> 2 <token>, where 2 is the protocol version and the token is what
# this hook returned last time.
# The answer is a token of our own on the first line, then the paths that have changed since that
# token, separated by NUL bytes. A single slash means: assume everything has changed.
# A real monitor — watchman, or Git's own daemon on a platform that has one — answers with the
# handful of paths that really did change, which is what makes the index refresh cheap.
printf 'yard-token\n'
printf '/\0'

$ cp ../policy/fsmonitor-all .git/hooks/fsmonitor-all

$ git config set core.fsmonitor .git/hooks/fsmonitor-all

$ GIT_TRACE2_PERF=1 GIT_TRACE2_PERF_BRIEF=1 git status --porcelain=v2 2>../trace-hook.txt >/dev/null

$ grep -E "fsm_hook|fsmonitor|child_start" ../trace-hook.txt | sed -e "s/.*| //"
label:query
..[ch0] class:? cd:/home/learner/lab/monorepo-operations/status/big argv:[.git/hooks/fsmonitor-all 2 builtin:fake]
..query/response-length:13
label:query
label:apply_results
..apply_count:0
label:apply_results

$ git status --short --branch
## main
```

Git ran the hook as a child process, passing the protocol version and the token the hook returned last time, and read a thirteen-byte answer. Our hook answers with a slash, which means *assume everything changed*, so `apply_count:0` — nothing could be marked clean — and status did its usual work.

That is not a speed-up; it is a wiring diagram. A real monitor — watchman, or Git's daemon on a platform that has one — answers with the handful of paths that actually changed, and Git marks every other index entry as clean without stating it.

```console runnable
$ git config unset core.fsmonitor

$ git update-index --no-fsmonitor

$ git update-index --fsmonitor
warning: core.fsmonitor is unset; set it if you really want to enable fsmonitor

$ git update-index --no-fsmonitor
```

`git update-index --fsmonitor` turns on the index extension by itself, and warns when `core.fsmonitor` is unset, because an extension nobody is feeding is just a slower index.

## Where that leaves it

```console runnable
$ git config list --local | grep -E "untracked|fsmonitor"
core.untrackedcache=true

$ git status --short --branch
## main

$ ls ..
big
policy
trace-back.txt
trace-cold.txt
trace-dirty.txt
trace-fsm.txt
trace-hook.txt
trace-off.txt
trace-warm.txt
```

One setting left on, which is the one worth keeping, and seven trace files in the lab folder to read at leisure.

The lesson underneath is the method rather than the settings: do not time a command twice and draw a conclusion. Turn on the trace, find the region, read the counter, change one thing and read it again. Trace2 reports the same regions for `git fetch`, `git merge` and `git log`, and the counters are the only honest measurement of a command fast enough that a clock cannot see it. For the index extensions these settings write, see [[index-and-tree-plumbing]]; for the rest of Trace2 and the places it writes, see [[debugging-and-automation]].

## Practice

```task
id: status-read-porcelain-v2
title: Read status by machine
goal: |
  Work in `~/lab/monorepo-operations/st-read/big`, where one file is staged, one is modified and not staged, and one is untracked.

  Save the full machine-readable status, with the branch headers, to `all.txt` in the lab folder, and a second copy with the untracked files left out to `tracked.txt`.
hints:
  - '`git status --porcelain=v2 --branch` is the full one.'
  - '`-uno` is the flag that leaves untracked files out.'
  - 'The lab folder is the one above `big`, so `../all.txt`.'
checks:
  - name: Both changed files are in the untracked-free copy
    run: "grep -c '^1 ' /home/learner/lab/monorepo-operations/st-read/tracked.txt"
    expect: "2"
  - name: And no untracked ones
    run: "grep -c '^?' /home/learner/lab/monorepo-operations/st-read/tracked.txt"
    expect: "0"
  - name: The full copy has the untracked file
    run: "grep -c '^?' /home/learner/lab/monorepo-operations/st-read/all.txt"
    expect: "1"
  - name: With the branch headers at the top
    run: "sed -n 2p /home/learner/lab/monorepo-operations/st-read/all.txt"
    expect: "# branch.head main"
setup: |
  STAT_DIR=/home/learner/lab/monorepo-operations/st-read
  @include shared/status-start.sh
  cd /home/learner/lab/monorepo-operations/st-read/big
  echo "The gate code changes every spring." >> dir01/file001.txt
  git add dir01/file001.txt
  echo "The hose is on the south wall." >> dir01/file002.txt
  echo "A note nobody has added." > dir03/scratch.md
solution: |
  cd ~/lab/monorepo-operations/st-read/big
  git status --porcelain=v2 --branch > ../all.txt
  git status --porcelain=v2 --branch -uno > ../tracked.txt
  cat ../tracked.txt
```

```task
id: status-measure-with-trace2
title: Measure a status
goal: |
  Work in `~/lab/monorepo-operations/st-trace/big`.

  Collect a brief Trace2 performance trace of one `git status --porcelain=v2` into `trace.txt` in the lab folder, and write the number of paths the directory walk visited — the number alone, nothing else — into `visited.txt` beside it.
hints:
  - '`GIT_TRACE2_PERF=1 GIT_TRACE2_PERF_BRIEF=1 git status ... 2>../trace.txt >/dev/null` puts the trace in a file and throws the status output away.'
  - 'The counter is on the line containing `paths-visited`.'
  - '`sed -e "s/.*://"` keeps what is after the last colon on a line.'
checks:
  - name: The trace is a real one
    run: "grep -c 'cmd_name' /home/learner/lab/monorepo-operations/st-trace/trace.txt"
    expect: "1"
  - name: It stated every tracked file for the index
    run: "grep -c 'preload/sum_lstat:3002' /home/learner/lab/monorepo-operations/st-trace/trace.txt"
    expect: "1"
  - name: The walk counter was recorded
    run: "grep -c 'paths-visited' /home/learner/lab/monorepo-operations/st-trace/trace.txt"
    expect: "1"
  - name: And the number was read out of it
    run: "cd /home/learner/lab/monorepo-operations/st-trace && test \"$(cat visited.txt)\" -gt 3000 && echo 'it walked the whole tree'"
    expect: "it walked the whole tree"
setup: |
  STAT_DIR=/home/learner/lab/monorepo-operations/st-trace
  @include shared/status-start.sh
solution: |
  cd ~/lab/monorepo-operations/st-trace/big
  GIT_TRACE2_PERF=1 GIT_TRACE2_PERF_BRIEF=1 git status --porcelain=v2 2>../trace.txt >/dev/null
  grep paths-visited ../trace.txt | sed -e "s/.*://" > ../visited.txt
  cat ../visited.txt
```

```task
id: status-turn-on-the-untracked-cache
title: Make the walk cheap
goal: |
  Work in `~/lab/monorepo-operations/st-cache/big`.

  Turn the untracked cache on with the configuration setting, warm it by running `git status` twice, then trace a third `git status --porcelain=v2` into `trace.txt` in the lab folder and write the `opendir` count — the number alone — into `opendir.txt` beside it.
hints:
  - '`git config set core.untrackedCache true` is the setting; the first status after it builds the cache.'
  - 'Run status twice before the traced one, or the trace measures the building rather than the using.'
  - 'The trace lines to look at all have the category `read_directo`.'
checks:
  - name: The setting is on
    run: "cd /home/learner/lab/monorepo-operations/st-cache/big && git config get core.untrackedCache"
    expect: "true"
  - name: The trace carries the cache counters
    run: "grep -c 'opendir' /home/learner/lab/monorepo-operations/st-cache/trace.txt"
    expect: "1"
  - name: Hardly any directory had to be opened
    run: "cd /home/learner/lab/monorepo-operations/st-cache && test \"$(cat opendir.txt)\" -lt 5 && echo 'the cache answered'"
    expect: "the cache answered"
  - name: And the walk was short
    run: "cd /home/learner/lab/monorepo-operations/st-cache && test \"$(grep paths-visited trace.txt | sed -e 's/.*://')\" -lt 200 && echo 'forty-odd paths, not three thousand'"
    expect: "forty-odd paths, not three thousand"
setup: |
  STAT_DIR=/home/learner/lab/monorepo-operations/st-cache
  @include shared/status-start.sh
  cd /home/learner/lab/monorepo-operations/st-cache/big
  touch -d '1 hour ago' . build dir??
solution: |
  cd ~/lab/monorepo-operations/st-cache/big
  git config set core.untrackedCache true
  git status > /dev/null
  git status > /dev/null
  GIT_TRACE2_PERF=1 GIT_TRACE2_PERF_BRIEF=1 git status --porcelain=v2 2>../trace.txt >/dev/null
  grep opendir ../trace.txt | sed -e "s/.*://" > ../opendir.txt
  cat ../opendir.txt
```

```task
id: status-wire-up-an-fsmonitor-hook
title: Wire up a filesystem monitor
goal: |
  Work in `~/lab/monorepo-operations/st-fsm`, which holds `big` and the hook `policy/fsmonitor-all`.

  Install the hook as `.git/hooks/fsmonitor-all`, point `core.fsmonitor` at it, and prove Git ran it by tracing one `git status --porcelain=v2` into `trace.txt` in the lab folder.
hints:
  - 'Copy the hook in and keep it executable; `cp` preserves the mode.'
  - '`core.fsmonitor` takes a path here, not `true` — `true` asks for the built-in daemon, which this platform does not have.'
  - 'The trace proves it: look for the child process Git started.'
checks:
  - name: The hook is installed and runnable
    run: "test -x /home/learner/lab/monorepo-operations/st-fsm/big/.git/hooks/fsmonitor-all && echo 'installed'"
    expect: "installed"
  - name: The setting points at it
    run: "cd /home/learner/lab/monorepo-operations/st-fsm/big && git config get core.fsmonitor"
    expect: ".git/hooks/fsmonitor-all"
  - name: Git ran it as a child process
    run: "grep -c 'fsmonitor-all 2 ' /home/learner/lab/monorepo-operations/st-fsm/trace.txt"
    expect: "1"
  - name: And read its answer
    run: "grep -c 'query/response-length' /home/learner/lab/monorepo-operations/st-fsm/trace.txt"
    expect: "1"
setup: |
  STAT_DIR=/home/learner/lab/monorepo-operations/st-fsm
  @include shared/status-start.sh
solution: |
  cd ~/lab/monorepo-operations/st-fsm/big
  cp ../policy/fsmonitor-all .git/hooks/fsmonitor-all
  git config set core.fsmonitor .git/hooks/fsmonitor-all
  GIT_TRACE2_PERF=1 GIT_TRACE2_PERF_BRIEF=1 git status --porcelain=v2 2>../trace.txt >/dev/null
  grep -E "fsm_hook|child_start" ../trace.txt | sed -e "s/.*| //"
```

## Check yourself

```quiz
id: status-v2-columns
question: "A porcelain v2 line reads `1 .M N... 100644 100644 100644 <oid> <oid>  dir01/file002.txt`, and the two object names are the same. What is the state of that file?"
options:
  - id: a
    text: "Modified in the working tree and not staged, so HEAD and the index still agree"
    correct: true
  - id: b
    text: "Staged and not modified since"
  - id: c
    text: "Unchanged; the line is reporting a mode change"
  - id: d
    text: "Untracked, with the modes left over from a previous commit"
explanation: |
  The two letters are staged first, unstaged second: `.M` is a clean index and a dirty working tree. That is also why the two object names match — they are the HEAD and index versions, which nothing has touched. The working tree's content has no object name in the line because Git has not hashed it, which is the other reason there are three modes and two hashes.
```

```quiz
id: status-trace-counters
question: "You want to know whether a setting made `git status` cheaper on a repository where the whole command takes four milliseconds. What is the measurement?"
options:
  - id: a
    text: "The Trace2 counters — `sum_lstat`, `paths-visited`, `opendir` — before and after"
    correct: true
  - id: b
    text: "The wall clock, averaged over ten runs"
  - id: c
    text: "The size of the index before and after"
  - id: d
    text: "`git count-objects -v`, which reports the scan cost"
explanation: |
  At that scale the clock measures the machine's mood, not the change: the variation between runs is larger than the difference you are looking for. The counters are deterministic — a stat per tracked file, a path per entry visited, an `opendir` per directory actually read — and they move only when Git really does less work.
```

```quiz
id: status-untracked-cache-forms
question: "You run `git update-index --untracked-cache` and the walk gets cheaper. A colleague clones the repository and sees no improvement. Why?"
options:
  - id: a
    text: "That command writes an index extension, which is local and not cloned; the setting that re-creates it is `core.untrackedCache`"
    correct: true
  - id: b
    text: "The cache needs a second warm-up run, which their clone has not had"
  - id: c
    text: "Their filesystem failed `--test-untracked-cache`"
  - id: d
    text: "The extension is in the clone, but their Git is too old to read it"
explanation: |
  Nothing about the untracked cache travels with a clone: the index is built locally, and an index extension is part of it. `core.untrackedCache=true` is a configuration setting, and configuration is not cloned either — but it is the thing to put in a setup script, because it re-creates the extension every time the index is written.
```

```quiz
id: status-fsmonitor-platforms
question: "`git fsmonitor--daemon status` says the daemon is not supported on this platform, and `core.fsmonitor=true` is accepted without complaint. What happens on the next `git status`?"
options:
  - id: a
    text: "Nothing: no daemon, no query, and the trace shows only an empty result being applied"
    correct: true
  - id: b
    text: "Git starts the daemon anyway and it fails on the first query"
  - id: c
    text: "Git falls back to the `fsmonitor-watchman` hook if one is installed"
  - id: d
    text: "`git status` refuses to run until the setting is removed"
explanation: |
  Accepting a setting is not the same as acting on it, which is exactly why the trace is worth reading: `core.fsmonitor=true` asks for the built-in daemon, and where there is no daemon there is nothing to ask. On such a platform the working option is the hook form — `core.fsmonitor` set to the path of a script that speaks the query protocol.
```
