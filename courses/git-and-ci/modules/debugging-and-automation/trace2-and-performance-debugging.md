---
id: trace2-and-performance-debugging
title: "Trace2 and performance debugging"
summary: "A 320-file clone with a bare remote behind a `file://` URL, and every tracing switch Git has pointed at it. This lesson starts with the old `GIT_TRACE` family, moves to the three Trace2 targets — normal, perf and event — reads a region tree and its data points, ranks regions by the time they took, follows a `git fetch` through six processes, and sets it all up from configuration that a repository is not allowed to supply."
minutes: 120
objectives:
  - "Use `GIT_TRACE`, `GIT_TRACE_SETUP` and `GIT_TRACE_PERFORMANCE`, and send any of them to a file"
  - "Distinguish Trace2's three targets — normal, perf, event — and choose one for the question at hand"
  - "Read a perf trace as a tree of regions with categories, labels and nesting"
  - "Find the data events that explain a slow command, such as lstat and directory-walk counts"
  - "Rank regions by elapsed time from the event stream, and say why the numbers differ between runs"
  - "Trace a `git fetch` across every process it starts, and read the session id as a process tree"
  - "Configure tracing with `trace2.*`, and explain why a repository's own config is ignored"
sources:
  - title: "git(1), environment variables"
    url: https://git-scm.com/docs/git#_environment_variables
  - title: "git-config(1), trace2 settings"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-code-trace2code
  - title: "Trace2 API documentation"
    url: https://git-scm.com/docs/api-trace2
resources:
  - title: "git-status(1), --untracked-files"
    url: https://git-scm.com/docs/git-status#Documentation/git-status.txt---untracked-filesltmodegt
    kind: reference
    note: "The option whose cost the untracked region measures."
  - title: "git-maintenance(1)"
    url: https://git-scm.com/docs/git-maintenance
    kind: reference
    note: "The process a fetch starts behind your back, and which the trace catches."
---

## A repository worth measuring

```console runnable
$ ls
kids.py
kinds.py
origin.git
procs.py
rank.py
up
work

$ cd work; git log --oneline | head -3
290cf4b round 11 of the revisions
f06adfd round 10 of the revisions
f1117d8 round 9 of the revisions

$ git ls-files | wc -l
320

$ git status --short
 M src/pack1/file1.txt
?? src/pack2/scratch.txt

$ git remote -v
origin	file:///home/learner/lab/debugging-and-automation/trace/origin.git (fetch)
origin	file:///home/learner/lab/debugging-and-automation/trace/origin.git (push)
```

Three hundred and twenty tracked files in forty directories, eleven commits of history, one modified file and one untracked file. `origin` is a bare repository reached through a `file://` URL, which matters later: a URL makes Git speak the real transport protocol and start a real `upload-pack`, where a plain path would take a shortcut.

Everything in this lesson is a switch you turn on from outside the command. None of it changes what Git does; all of it changes what Git says about what it did.

## The old trace variables

```console runnable
$ GIT_TRACE=1 git status --short
04:13:31.497825 git.c:502               trace: built-in: git status --short
 M src/pack1/file1.txt
?? src/pack2/scratch.txt

$ GIT_TRACE_SETUP=1 git status --short
04:13:31.499134 trace.c:316             setup: git_dir: .git
04:13:31.499143 trace.c:317             setup: git_common_dir: .git
04:13:31.499144 trace.c:318             setup: worktree: /home/learner/lab/debugging-and-automation/trace/work
04:13:31.499144 trace.c:319             setup: cwd: /home/learner/lab/debugging-and-automation/trace/work
04:13:31.499145 trace.c:320             setup: prefix: (null)
04:13:31.499146 chdir-notify.c:86       setup: chdir from '/home/learner/lab/debugging-and-automation/trace/work' to '/home/learner/lab/debugging-and-automation/trace/work'
 M src/pack1/file1.txt
?? src/pack2/scratch.txt

$ GIT_TRACE_PERFORMANCE=1 git status --short
04:13:31.500640 read-cache.c:2368       performance: 0.000104583 s:  read cache .git/index
04:13:31.501212 read-cache.c:1608       performance: 0.000549959 s:  refresh index
04:13:31.501243 diff-lib.c:296          performance: 0.000003750 s:  diff-files
04:13:31.501367 unpack-trees.c:2012     performance: 0.000000833 s:    traverse_trees
04:13:31.501372 unpack-trees.c:443      performance: 0.000000083 s:    check_updates
04:13:31.501374 unpack-trees.c:2109     performance: 0.000013167 s:   unpack_trees
04:13:31.501376 diff-lib.c:654          performance: 0.000017250 s:  diff-index
04:13:31.501389 name-hash.c:619         performance: 0.000005125 s:  initialize name hash
04:13:31.501585 read-cache.c:3094       performance: 0.000072417 s:  write index, changed mask = 0
04:13:31.501619 trace.c:416             performance: 0.001148250 s: git command: git status --short
 M src/pack1/file1.txt
?? src/pack2/scratch.txt
```

`GIT_TRACE=1` is the oldest of them and still the first one to reach for. It prints one line here — `trace: built-in: git status --short` — and that one line answers a surprisingly common question: what did my alias actually run? Aliases, built-ins and external commands all announce themselves.

`GIT_TRACE_SETUP=1` prints what Git concluded during startup: the git directory, the common directory, the worktree, the current directory, and the prefix — the path from the repository root to where you are standing, which is `(null)` at the top. When a command claims not to be in a repository, or finds the wrong one, this is the trace that explains it in five lines.

`GIT_TRACE_PERFORMANCE=1` is the original profiler: one line per instrumented step with the seconds it took, and a final line for the command as a whole. Read it from the bottom. Here the whole command took about a millisecond and the biggest single piece was refreshing the index.

All three take the same values. `1`, `2` or `true` means standard error; a number from 3 to 9 means that file descriptor; and an absolute path means append to that file. A relative path is not one of the options, which is a rule the Trace2 variables enforce rather more loudly.

The timings in this lesson are from one run on one machine. Yours will differ, and so will the next run of the same command — the shape is what you read, not the digits.

## Trace2, the normal target

```console runnable
$ GIT_TRACE2=1 git status --short
04:13:31.502048 common-init.c:57                  version 2.53.0
04:13:31.502055 common-init.c:58                  start git status --short
04:13:31.502077 compat/linux/procinfo.c:170       cmd_ancestry zsh <- sh
04:13:31.502111 repository.c:237                  worktree /home/learner/lab/debugging-and-automation/trace/work
04:13:31.502138 git.c:503                         cmd_name status (status)
04:13:31.503108 git.c:782                         exit elapsed:0.001102 code:0
04:13:31.503115 trace2/tr2_tgt_normal.c:128       atexit elapsed:0.001109 code:0
 M src/pack1/file1.txt
?? src/pack2/scratch.txt

$ GIT_TRACE2_BRIEF=1 GIT_TRACE2=1 git status --short
version 2.53.0
start git status --short
cmd_ancestry zsh <- sh
worktree /home/learner/lab/debugging-and-automation/trace/work
cmd_name status (status)
exit elapsed:0.001061 code:0
atexit elapsed:0.001068 code:0
 M src/pack1/file1.txt
?? src/pack2/scratch.txt
```

Trace2 is the newer machinery, and it has three targets that can be enabled independently. `GIT_TRACE2` is the normal one: a human-readable summary of the command rather than its internals.

Seven lines. `version` is the Git version. `start` is the full argument vector as the process received it. `cmd_ancestry` is the chain of parent process names — here `zsh <- sh`, the shell that ran the capture — which is how you find out who invoked a Git command you did not invoke yourself. `worktree` is the repository it settled on. `cmd_name` is the canonical command name with its hierarchy in brackets. Then `exit` and `atexit`, each with the elapsed time and the status.

`GIT_TRACE2_BRIEF=1` drops the timestamp and source-file columns from every line. Every target has a matching brief switch, and for reading on a terminal they are usually worth setting.

## The perf target and its regions

```console runnable
$ T=/home/learner/lab/debugging-and-automation/trace

$ GIT_TRACE2_PERF=perf.txt git status --short
warning: trace2: unknown value for 'GIT_TRACE2_PERF': 'perf.txt'
 M src/pack1/file1.txt
?? src/pack2/scratch.txt

$ GIT_TRACE2_PERF_BRIEF=1 GIT_TRACE2_PERF=$T/perf.txt git status --short
 M src/pack1/file1.txt
?? src/pack2/scratch.txt

$ wc -l < $T/perf.txt
54

$ cut -d"|" -f3,7,8 $T/perf.txt | sed -n "1,12p"
 version      |              | 2.53.0
 start        |              | git status --short
 cmd_ancestry |              | ancestry:[zsh sh]
 def_repo     |              | worktree:/home/learner/lab/debugging-and-automation/trace/work
 cmd_name     |              | status (status)
 region_enter | index        | label:do_read_index .git/index
 region_enter | cache_tree   | ..label:read
 region_leave | cache_tree   | ..label:read
 data         | index        | ..read/version:2
 data         | index        | ..read/cache_nr:320
 region_leave | index        | label:do_read_index .git/index
 region_enter | index        | label:refresh

$ cut -d"|" -f3,7,8 $T/perf.txt | sed -n "32,49p"
 region_enter | status       | label:untracked
 region_enter | dir          | ..label:read_directory
 region_enter | index        | ....label:name-hash-init
 region_leave | index        | ....label:name-hash-init
 data         | read_directo | ....path:
 data         | read_directo | ....directories-visited:42
 data         | read_directo | ....paths-visited:363
 region_leave | dir          | ..label:read_directory
 region_leave | status       | label:untracked
 region_enter | index        | label:do_write_index /home/learner/lab/debugging-and-automation/trace/work/.git/index.lock
 region_enter | cache_tree   | ..label:write
 region_leave | cache_tree   | ..label:write
 data         | index        | ..write/version:2
 data         | index        | ..write/cache_nr:320
 region_leave | index        | label:do_write_index /home/learner/lab/debugging-and-automation/trace/work/.git/index.lock
 data         | status       | count/changed:1
 data         | status       | count/untracked:1
 data         | status       | count/ignored:0
```

`GIT_TRACE2_PERF` is where the detail lives, and the first thing it does here is refuse a relative path: `warning: trace2: unknown value`. The target has to be `1`, `2`, `true`, a file descriptor, or an absolute path — the same rules as the old variables, but with a warning instead of silence. Written to a file, the trace stays out of the command's own output, which is what you want when the command's output is the thing you are measuring.

Fifty-odd lines for `git status`. The columns, after the brief switch removes the first two, are: the depth `d0`, the thread name, the event, the repository, the absolute time since the process started, the time this region took, the category, and the label. Cutting out the event, the category and the label gives the structure.

Reading it from the top: the index is read, and the index category reports the on-disk format version and that it holds 320 entries. The index is refreshed. Then `status` enters its own regions — `worktrees`, `index`, `untracked` — with diff and unpack-trees work nested inside them.

The nesting is in the label, as a prefix of dots: two dots for one level in, four for two. The category column is fixed width and truncated, which is why `read_directory` appears as `read_directo` and the statistics line ends up under `traverse_tre`. That truncation is a display choice of this format only; the event format below keeps the full names.

The second window is the part that matters for `git status` specifically. The `untracked` region contains `read_directory`, and `read_directory` reports what it did: 42 directories visited and 363 paths visited. Then the index is written back — the refresh found stat information worth saving — and three counts come out: one changed file, one untracked file, no ignored files.

## The event target

```console runnable
$ GIT_TRACE2_EVENT=$T/ev.json git status --short > /dev/null

$ wc -l < $T/ev.json
47

$ head -2 $T/ev.json | cut -c1-120
{"event":"version","sid":"20261021T041331.508960Z-Hf937c37e-P00213edf","thread":"main","time":"2026-10-21T04:13:31.50897
{"event":"start","sid":"20261021T041331.508960Z-Hf937c37e-P00213edf","thread":"main","time":"2026-10-21T04:13:31.508975Z

$ grep cmd_name $T/ev.json | python3 -m json.tool
{
    "event": "cmd_name",
    "sid": "20261021T041331.508960Z-Hf937c37e-P00213edf",
    "thread": "main",
    "time": "2026-10-21T04:13:31.509025Z",
    "file": "git.c",
    "line": 503,
    "name": "status",
    "hierarchy": "status"
}

$ cat ../kinds.py
import json, sys, collections
c = collections.Counter()
for line in open(sys.argv[1]):
    c[json.loads(line)["event"]] += 1
for k in sorted(c):
    print("%-13s %d" % (k, c[k]))

$ python3 ../kinds.py $T/ev.json
atexit        1
cmd_ancestry  1
cmd_name      1
data          9
data_json     1
def_repo      1
exit          1
region_enter  15
region_leave  15
start         1
version       1

$ GIT_TRACE2_EVENT_NESTING=1 GIT_TRACE2_EVENT=$T/ev1.json git status --short > /dev/null

$ grep -c region_ $T/ev.json; grep -c region_ $T/ev1.json
30
14
```

`GIT_TRACE2_EVENT` writes the same material as JSON, one object per line, and it is the target to use when something other than a person is going to read it.

Every event carries the same frame: the event name, the session id, the thread, a timestamp, and the source file and line that emitted it. Then the fields that belong to that event — `cmd_name` adds `name` and `hierarchy`, `region_leave` adds `t_rel`, `data` adds a category, a key and a value.

The session id is worth a second look. It is a timestamp, a hash of the host name, and the process id, and a child process gets its parent's id with its own appended after a slash. That makes the flat stream reconstructible into a tree, which the fetch section does.

Counting event kinds is the quickest way to see the shape of a trace: here, one process, fifteen regions entered and fifteen left, nine data points, and a single `data_json` carrying a statistics object.

The last pair of commands is a trap worth knowing. The event target omits regions nested deeper than `trace2.eventNesting`, which defaults to 2 — so the event stream has fewer regions than the perf trace of the same command, and raising the limit brings them back. If you are comparing the two formats and the numbers do not agree, this is usually why.

## Finding the expensive part

```console runnable
$ cat ../rank.py
import json, sys
rows = []
for line in open(sys.argv[1]):
    e = json.loads(line)
    if e["event"] == "region_leave":
        rows.append((e["t_rel"], e["category"], e["label"]))
rows.sort(reverse=True)
for t, c, l in rows[:5]:
    print("%.6f  %-12s %s" % (t, c, l))

$ python3 ../rank.py $T/ev.json
0.000502  index        refresh
0.000119  status       untracked
0.000114  dir          read_directory
0.000076  index        do_write_index
0.000063  status       index

$ grep -E "sum_lstat|directories-visited|paths-visited|count/" $T/perf.txt | cut -d"|" -f3,8
 data         | ..refresh/sum_lstat:320
 data         | ....directories-visited:42
 data         | ....paths-visited:363
 data         | count/changed:1
 data         | count/untracked:1
 data         | count/ignored:0

$ GIT_TRACE2_PERF_BRIEF=1 GIT_TRACE2_PERF=$T/uno.txt git status --short -uno > /dev/null

$ grep -c read_directory $T/perf.txt; grep -c read_directory $T/uno.txt
2
0

$ grep "label:untracked" $T/uno.txt | cut -d"|" -f3,6,7
 region_enter |           | status
 region_leave |  0.000001 | status
```

With the event stream in hand, ranking the regions is nine lines of Python: keep every `region_leave`, sort on `t_rel`, print the top five. On a repository this size the answer is uninteresting and the method is the point — on a real one, the first line of that list is where your time went.

The data events are the other half of the story, and often the more useful half, because they are counts rather than durations and counts do not change between runs. The refresh did 320 lstat calls, one per tracked file. The directory walk visited 42 directories and 363 paths. The result was one changed file and one untracked file.

Then the experiment that turns a measurement into a decision. Running the same command with `-uno` — do not look for untracked files — removes `read_directory` from the trace entirely: two mentions become none. The `untracked` region is still entered and left, because the counting code still runs, but it has nothing to do, and the directory walk that dominated this command is gone.

That is the whole method. Find the region with the time in it, find the option or configuration that governs it, and measure again. [[packs-and-performance]] does the same thing for object access, where the regions to watch are packing and delta resolution rather than directory walks.

## One command, six processes

```console runnable
$ mkdir $T/traces

$ GIT_TRACE2_EVENT=$T/traces git fetch
From file:///home/learner/lab/debugging-and-automation/trace/origin
   290cf4b..1158c77  main       -> origin/main

$ ls $T/traces | wc -l
6

$ ls $T/traces | head -2
20261021T041331.555496Z-Hf937c37e-P00213ef5
20261021T041331.556203Z-Hf937c37e-P00213ef7

$ cat $T/traces/* > $T/fetch.json; python3 ../kinds.py $T/fetch.json
atexit        7
child_exit    5
child_start   5
cmd_ancestry  6
cmd_name      6
data          10
data_json     1
def_repo      4
exit          7
region_enter  12
region_leave  12
start         6
version       6

$ cat ../kids.py
import json, sys
for line in open(sys.argv[1]):
    e = json.loads(line)
    if e["event"] == "child_start":
        print("start", e["child_id"], e["child_class"], " ".join(e["argv"]))
    elif e["event"] == "child_exit":
        print("exit ", e["child_id"], "code", e["code"], "%.6f s" % e["t_rel"])

$ python3 ../kids.py $T/fetch.json
start 0 transport/file git-upload-pack '/home/learner/lab/debugging-and-automation/trace/origin.git'
start 1 ? git unpack-objects -q --pack_header=2,10
exit  1 code 0 0.001170 s
exit  0 code 0 0.003665 s
start 2 ? git rev-list --objects --stdin --not --exclude-hidden=fetch --all --quiet --alternate-refs
exit  2 code 0 0.000804 s
start 3 ? git maintenance run --auto --no-quiet --detach
exit  3 code 0 0.000549 s
start 0 ? git pack-objects --revs --thin --stdout --delta-base-offset --include-tag
exit  0 code 0 0.001353 s

$ cat ../procs.py
import json, sys
seen = {}
order = []
for line in open(sys.argv[1]):
    e = json.loads(line)
    sid = e["sid"]
    if sid not in seen:
        seen[sid] = "?"
        order.append(sid)
    if e["event"] == "cmd_name":
        seen[sid] = e["name"]
for sid in order:
    print("  " * sid.count("/") + seen[sid])

$ python3 ../procs.py $T/fetch.json
fetch
  upload-pack
    pack-objects
  unpack-objects
  rev-list
  maintenance
```

A Trace2 target that is an existing directory instead of a file gets one trace file per process, named for the session id. That is the right way to trace anything that starts children, which is nearly everything interesting.

`git fetch` over a `file://` URL starts five of them. Concatenating the six files and counting event kinds shows six `version` events — one per process — but seven `exit` events, which is not a miscount: `git maintenance run --detach` forks a worker that inherits both the trace file and the session id, so that one file holds two exits.

The child events in the fetch's own trace give the argument vectors: `git-upload-pack` with the repository path, classified as `transport/file`; then `unpack-objects` to receive the pack, `rev-list` for the connectivity check, and `maintenance` to decide whether any upkeep is due. Each `child_exit` carries the status and the elapsed time, so a slow child is visible without instrumenting it separately.

The child ids are per-process and start again at zero in each one, which is why `pack-objects` is also child 0 — it is a child of `upload-pack`, not of `fetch`. Rebuilding the tree from the session ids sorts that out: count the slashes in the id and indent by the result, and the six processes come out in their real shape, with `pack-objects` under `upload-pack` where it belongs. The negotiation those two processes carry out is the subject of [[protocols-and-negotiation]]; here it is just two more lines in a trace.

## Turning it on without an environment variable

```console runnable
$ printf "[trace2]\n\tperfTarget = %s/cfg.txt\n\tconfigParams = core.*,remote.*.url\n\tenvVars = TERM\n" $T > $T/gitconfig

$ cat $T/gitconfig
[trace2]
	perfTarget = /home/learner/lab/debugging-and-automation/trace/cfg.txt
	configParams = core.*,remote.*.url
	envVars = TERM

$ TERM=dumb GIT_CONFIG_GLOBAL=$T/gitconfig git status --short > /dev/null

$ grep -E "def_param|def_env" $T/cfg.txt | cut -d"|" -f3,7,8,9
 main                     |           | scope:local  | core.repositoryformatversion:0
 main                     |           | scope:local  | core.filemode:true
 main                     |           | scope:local  | core.bare:false
 main                     |           | scope:local  | core.logallrefupdates:true
 main                     |           | scope:local  | remote.origin.url:file:///home/learner/lab/debugging-and-automation/trace/origin.git
 main                     |           | scope:comman | TERM:dumb

$ git config set trace2.perfTarget $T/local.txt

$ git status --short > /dev/null; ls $T/local.txt
ls: cannot access '/home/learner/lab/debugging-and-automation/trace/local.txt': No such file or directory

$ git config unset trace2.perfTarget

$ GIT_TRACE2_DST_DEBUG=1 GIT_TRACE2_PERF=/nowhere/at/all/p.txt git status --short > /dev/null
warning: trace2: could not open '/nowhere/at/all/p.txt' for 'GIT_TRACE2_PERF' tracing: No such file or directory
```

Setting a variable per command is fine for an experiment and no good for catching something intermittent. The `trace2.*` settings do the same job from configuration: `perfTarget`, `normalTarget` and `eventTarget` for the destinations, `configParams` and `envVars` for extra context, plus the brief and nesting switches.

`configParams` takes patterns and emits a `def_param` event for each matching setting, with the scope it came from. Asking for `core.*` and `remote.*.url` reports the four core settings this repository has and the remote URL, each tagged `scope:local`. `envVars` does the same for environment variables, reporting `TERM` with scope `command`. On a repository where something behaves differently for one person, those two settings answer "what is different about their setup" in one trace.

Then the restriction that catches everybody once. Setting `trace2.perfTarget` in the repository's own config does nothing at all: the command runs, no file appears, no warning is printed. Trace2 is configured before the repository config is read, so only the system and global files count — which is exactly why the demonstration above uses a global config file supplied through `GIT_CONFIG_GLOBAL` rather than a repository setting. [[configuration-and-credentials]] has the general rule about which settings a repository is trusted to supply.

Last, the silence. A target that cannot be opened disables tracing without a word, because an unwritable trace path should never break the command. `GIT_TRACE2_DST_DEBUG=1` turns that silence into a warning naming the path and the reason — the first thing to try when a trace you asked for did not appear.

## What the manual says

```console runnable
$ MANWIDTH=78 git help git 2>/dev/null | col -bx | sed -n "/^       GIT_TRACE$/,+15p"
       GIT_TRACE
           Enables general trace messages, e.g. alias expansion, built-in
           command execution and external command execution.

           If this variable is set to "1", "2" or "true" (comparison is case
           insensitive), trace messages will be printed to stderr.

           If the variable is set to an integer value greater than 2 and
           lower than 10 (strictly) then Git will interpret this value as an
           open file descriptor and will try to write the trace messages into
           this file descriptor.

           Alternatively, if the variable is set to an absolute path
           (starting with a / character), Git will interpret this as a file
           path and will try to append the trace messages to it.


$ MANWIDTH=78 git help git 2>/dev/null | col -bx | sed -n "/^       GIT_TRACE_SETUP$/,+4p"
       GIT_TRACE_SETUP
           Enables trace messages printing the .git, working tree and current
           working directory after Git has completed its setup phase. See
           GIT_TRACE for available trace output options.


$ MANWIDTH=78 git help config 2>/dev/null | col -bx | sed -n "/^       Trace2 config settings are only read/,+2p"
       Trace2 config settings are only read from the system and global config
       files; repository local and worktree config files and -c command line
       arguments are not respected.

$ MANWIDTH=78 git help config 2>/dev/null | col -bx | sed -n "/^       trace2.configParams$/,+6p"
       trace2.configParams
           A comma-separated list of patterns of "important" config settings
           that should be recorded in the trace2 output. For example,
           core.*,remote.*.url would cause the trace2 output to contain
           events listing each configured remote. May be overridden by the
           GIT_TRACE2_CONFIG_PARAMS environment variable. Unset by default.


$ MANWIDTH=78 git help config 2>/dev/null | col -bx | sed -n "/^       trace2.eventNesting$/,+4p"
       trace2.eventNesting
           Integer. Specifies desired depth of nested regions in the event
           output. Regions deeper than this value will be omitted. May be
           overridden by the GIT_TRACE2_EVENT_NESTING environment variable.
           Defaults to 2.

$ MANWIDTH=78 git help config 2>/dev/null | col -bx | sed -n "/^       trace2.destinationDebug$/,+5p"
       trace2.destinationDebug
           Boolean. When true Git will print error messages when a trace
           target destination cannot be opened for writing. By default, these
           errors are suppressed and tracing is silently disabled. May be
           overridden by the GIT_TRACE2_DST_DEBUG environment variable.
```

Six passages.

`git(1)` on `GIT_TRACE` and the values every trace variable accepts: `1`, `2` or `true` for standard error; an integer from 3 to 9 for a file descriptor; an absolute path, starting with a slash, to append to a file. Unsetting it, or `0` or `false`, turns it off.

`git(1)` on `GIT_TRACE_SETUP`, which prints the git directory, working tree and current working directory after Git has finished its setup phase — the five lines that answer "which repository did it find".

`git-config(1)` on where Trace2 settings may live: only the system and global config files, with repository local and worktree config and `-c` arguments not respected. One sentence, and it is the reason a repository cannot turn tracing on for you — or redirect yours into a file of its choosing.

`trace2.configParams`, whose example is the one used here: `core.*,remote.*.url` causes the output to contain events listing each configured remote.

`trace2.eventNesting`, an integer specifying the desired depth of nested regions in the event output, with regions deeper than that omitted, defaulting to 2.

And `trace2.destinationDebug`, which makes Git print error messages when a trace destination cannot be opened, instead of suppressing them and silently disabling tracing.

The next lesson is the last in this module, and it changes register completely: not what Git did, but how to find the command you needed in the first place.

```task
id: t2p-turn-on-the-old-switches
title: Ask Git what it just did
goal: |
  `~/lab/debugging-and-automation/timing` holds `work`, a 320-file clone with one modified and one untracked file.

  Run `git status --short` under three of the old trace variables and record what each one tells you, without the timestamps and source locations. Write four files in the lab directory:

  - `builtin.txt`: the trace message `GIT_TRACE` prints, from `trace:` onwards;
  - `worktree.txt`: the worktree path `GIT_TRACE_SETUP` reports, the path only;
  - `total.txt`: the label on the last line of the `GIT_TRACE_PERFORMANCE` output — everything after the seconds;
  - `warn.txt`: the warning Git prints when `GIT_TRACE2_PERF` is given the relative path `perf.txt`.
hints:
  - 'Every one of these writes to standard error, so redirect it into the pipe before filtering.'
  - '`grep -o` prints only the matching part of the line, which is enough for the first one.'
  - 'For the middle two, match the line you want and then cut the prefix off with `sed`.'
  - 'The last one needs no trace to be produced at all — the warning is the whole answer.'
checks:
  - name: The command Git dispatched to
    run: "cd /home/learner/lab/debugging-and-automation/timing && cat builtin.txt"
    expect: "trace: built-in: git status --short"
  - name: The worktree it settled on
    run: "cd /home/learner/lab/debugging-and-automation/timing && cat worktree.txt"
    expect: "/home/learner/lab/debugging-and-automation/timing/work"
  - name: The total, which is the last line of the performance trace
    run: "cd /home/learner/lab/debugging-and-automation/timing && cat total.txt"
    expect: "git command: git status --short"
  - name: And a relative path is not one of the accepted values
    run: "cd /home/learner/lab/debugging-and-automation/timing && cat warn.txt"
    expect: "warning: trace2: unknown value for 'GIT_TRACE2_PERF': 'perf.txt'"
setup: |
  TRACE_DIR=/home/learner/lab/debugging-and-automation/timing
  @include shared/trace-start.sh
solution: |
  cd ~/lab/debugging-and-automation/timing/work
  GIT_TRACE=1 git status --short 2>&1 | grep -o "trace: built-in.*" > ../builtin.txt
  GIT_TRACE_SETUP=1 git status --short 2>&1 | grep "setup: worktree" | sed "s/.*worktree: //" > ../worktree.txt
  GIT_TRACE_PERFORMANCE=1 git status --short 2>&1 | grep "git command" | sed "s/.* s: //" > ../total.txt
  GIT_TRACE2_PERF=perf.txt git status --short 2>&1 | grep warning > ../warn.txt
```

```task
id: t2p-read-the-data-points
title: Measure the directory walk
goal: |
  `~/lab/debugging-and-automation/regions` holds the same clone.

  Write a perf trace of `git status --short` to a file and read the counts out of it, then show what the untracked-files option does to the walk. Write four files in the lab directory:

  - `lstat.txt`: the value of the index refresh's `sum_lstat` data point;
  - `dirs.txt`: the number of directories the directory walk visited;
  - `paths.txt`: the number of paths it visited;
  - `walk.txt`: how many lines mention `read_directory` in a perf trace of the same command run with untracked files turned off.
hints:
  - 'The perf target must be an absolute path; a relative one is refused with a warning.'
  - 'A trace target is appended to, not truncated, so take the last matching line if you run a command twice.'
  - 'Each data point is printed as its name, a colon and its value — cut everything up to the colon.'
  - '`git status -uno` is the run that skips the walk; count the matching lines rather than reading them.'
checks:
  - name: One lstat per tracked file
    run: "cd /home/learner/lab/debugging-and-automation/regions && cat lstat.txt"
    expect: "320"
  - name: Forty directories plus the root and src
    run: "cd /home/learner/lab/debugging-and-automation/regions && cat dirs.txt"
    expect: "42"
  - name: And every path inside them
    run: "cd /home/learner/lab/debugging-and-automation/regions && cat paths.txt"
    expect: "363"
  - name: Turning untracked files off removes the walk entirely
    run: "cd /home/learner/lab/debugging-and-automation/regions && cat walk.txt"
    expect: "0"
setup: |
  TRACE_DIR=/home/learner/lab/debugging-and-automation/regions
  @include shared/trace-start.sh
solution: |
  cd ~/lab/debugging-and-automation/regions/work
  T=/home/learner/lab/debugging-and-automation/regions
  GIT_TRACE2_PERF_BRIEF=1 GIT_TRACE2_PERF=$T/perf.txt git status --short > /dev/null
  grep "sum_lstat" $T/perf.txt | tail -1 | sed "s/.*sum_lstat://" > ../lstat.txt
  grep "directories-visited" $T/perf.txt | tail -1 | sed "s/.*visited://" > ../dirs.txt
  grep "paths-visited" $T/perf.txt | tail -1 | sed "s/.*visited://" > ../paths.txt
  GIT_TRACE2_PERF_BRIEF=1 GIT_TRACE2_PERF=$T/uno.txt git status --short -uno > /dev/null
  grep -c read_directory $T/uno.txt > ../walk.txt || true
```

```task
id: t2p-follow-the-children
title: Count the processes a fetch starts
goal: |
  `~/lab/debugging-and-automation/children` holds the same clone, two commits behind its remote.

  Trace two fetches into two directories — the first has work to do, the second has none — and compare them. Write four files in the lab directory:

  - `files.txt`: how many trace files each run produced, the two numbers on one line;
  - `first.txt`: the command names recorded by the first run, sorted, on one line;
  - `second.txt`: the same for the second run;
  - `class.txt`: the one child classification in the first run that is not a question mark.
hints:
  - 'A Trace2 target that names an existing directory writes one file per process into it, so create the directories first.'
  - 'Each process records its own name in a `cmd_name` event, as a `name` field.'
  - '`cut -d` takes a double quote as its delimiter, which is the easy way into a JSON field.'
  - 'Children that Git does not classify record a question mark, so exclude that one character to find the classified one.'
checks:
  - name: Six processes, then four
    run: "cd /home/learner/lab/debugging-and-automation/children && cat files.txt"
    expect: "6 4"
  - name: A transfer needs a packer and an unpacker
    run: "cd /home/learner/lab/debugging-and-automation/children && cat first.txt"
    expect: "fetch maintenance pack-objects rev-list unpack-objects upload-pack"
  - name: An up-to-date fetch still asks, checks and tidies
    run: "cd /home/learner/lab/debugging-and-automation/children && cat second.txt"
    expect: "fetch maintenance rev-list upload-pack"
  - name: The one child Git classifies is the transport
    run: "cd /home/learner/lab/debugging-and-automation/children && cat class.txt"
    expect: "transport/file"
setup: |
  TRACE_DIR=/home/learner/lab/debugging-and-automation/children
  @include shared/trace-start.sh
solution: |
  cd ~/lab/debugging-and-automation/children/work
  T=/home/learner/lab/debugging-and-automation/children
  mkdir $T/t1 $T/t2
  GIT_TRACE2_EVENT=$T/t1 git fetch
  GIT_TRACE2_EVENT=$T/t2 git fetch
  a=$(ls $T/t1 | wc -l); b=$(ls $T/t2 | wc -l); echo "$a $b" > ../files.txt
  grep -ho '"name":"[a-z-]*"' $T/t1/* | cut -d'"' -f4 | sort | xargs > ../first.txt
  grep -ho '"name":"[a-z-]*"' $T/t2/* | cut -d'"' -f4 | sort | xargs > ../second.txt
  grep -ho '"child_class":"[^?][^"]*"' $T/t1/* | cut -d'"' -f4 > ../class.txt
```

```task
id: t2p-configure-the-tracing
title: Turn tracing on from configuration
goal: |
  `~/lab/debugging-and-automation/knobs` holds the same clone.

  Set the tracing up from a configuration file instead of the environment, ask it for extra context, and find out which configuration files are allowed to do that. Write four files in the lab directory:

  - `param.txt`: the `def_param` entry for the remote URL, from the colon-separated name and value onwards;
  - `env.txt`: the `def_env` entry recorded for `TERM` when the command runs with `TERM` set to `dumb`;
  - `local.txt`: how many files exist at the target named by a `trace2.perfTarget` set in the repository's own config, after running a command;
  - `dst.txt`: the warning Git prints for an unwritable target when destination debugging is on.
hints:
  - 'Write a config file of your own and point `GIT_CONFIG_GLOBAL` at it; `trace2.configParams` and `trace2.envVars` both take comma-separated patterns.'
  - 'Each entry is the last column of its line, so cut everything up to the last column separator.'
  - 'For the third file, set the repository config, run a command, then count the files at that path — the answer is what the manual says it is.'
  - 'The last one needs `GIT_TRACE2_DST_DEBUG` and a path in a directory that does not exist.'
checks:
  - name: The remote URL, recorded because it matched a pattern
    run: "cd /home/learner/lab/debugging-and-automation/knobs && cat param.txt"
    expect: "remote.origin.url:file:///home/learner/lab/debugging-and-automation/knobs/origin.git"
  - name: And an environment variable, recorded the same way
    run: "cd /home/learner/lab/debugging-and-automation/knobs && cat env.txt"
    expect: "TERM:dumb"
  - name: A repository cannot turn tracing on for you
    run: "cd /home/learner/lab/debugging-and-automation/knobs && cat local.txt"
    expect: "0"
  - name: And a target that cannot be opened says so only when asked
    run: "cd /home/learner/lab/debugging-and-automation/knobs && cat dst.txt"
    expect: "warning: trace2: could not open '/nowhere/at/all/p.txt' for 'GIT_TRACE2_PERF' tracing: No such file or directory"
setup: |
  TRACE_DIR=/home/learner/lab/debugging-and-automation/knobs
  @include shared/trace-start.sh
solution: |
  cd ~/lab/debugging-and-automation/knobs/work
  T=/home/learner/lab/debugging-and-automation/knobs
  printf '[trace2]\n\tperfTarget = %s/cfg.txt\n\tconfigParams = remote.*.url\n\tenvVars = TERM\n' $T > $T/gitconfig
  TERM=dumb GIT_CONFIG_GLOBAL=$T/gitconfig git status --short > /dev/null
  grep "remote.origin.url" $T/cfg.txt | sed "s/.*| //" > ../param.txt
  grep "TERM:" $T/cfg.txt | sed "s/.*| //" > ../env.txt
  git config set trace2.perfTarget $T/norepo.txt
  git status --short > /dev/null
  ls $T/norepo.txt 2>/dev/null | wc -l > ../local.txt
  git config unset trace2.perfTarget
  GIT_TRACE2_DST_DEBUG=1 GIT_TRACE2_PERF=/nowhere/at/all/p.txt git status --short 2>&1 | grep warning > ../dst.txt
```

```quiz
id: t2p-target-values
question: "A script sets `GIT_TRACE2_PERF=trace.txt` before running Git and then finds no trace file. What happened?"
options:
  - id: a
    text: "A trace target must be 1, 2 or true, a file descriptor from 3 to 9, or an absolute path — a relative path is rejected with a warning and no tracing happens"
    correct: true
  - id: b
    text: "The file was written into the repository's git directory instead of the current directory"
  - id: c
    text: "The perf target only writes when a command takes longer than a threshold, and this one was too fast"
  - id: d
    text: "`GIT_TRACE2_PERF` only accepts a directory, and a file name is silently ignored"
explanation: |
  Every trace variable, old and new, takes the same set of values: a truthy number or `true` for standard error, a small integer for an already-open file descriptor, or a path beginning with a slash to append to. A relative path is none of those, and Trace2 says so — `warning: trace2: unknown value` — then carries on without tracing, because a bad trace setting must never stop the command. Writing to a file rather than standard error is usually what you want anyway, since it keeps the trace out of the output you are trying to read.
```

```quiz
id: t2p-protected-config
question: "You add `trace2.perfTarget` to a repository's own `.git/config`, run a command, and no trace appears — with no error. Why?"
options:
  - id: a
    text: "Trace2 settings are read only from the system and global config; repository, worktree and `-c` settings are ignored"
    correct: true
  - id: b
    text: "The setting needs `trace2.perfBrief` alongside it before it takes effect"
  - id: c
    text: "Repository config is read too late for `git status`, but would work for a slower command"
  - id: d
    text: "The value has to be quoted in the config file, and an unquoted path is discarded"
explanation: |
  Trace2 is configured before the repository's config is read, and the manual states the consequence outright: Trace2 config settings are only read from the system and global config files, while repository local and worktree config files and `-c` command-line arguments are not respected. That is a safety property as much as an implementation detail — a repository you clone cannot switch tracing on, and cannot name the file your traces are written to. To configure tracing per project you point `GIT_CONFIG_GLOBAL` at a file of your own, or set the environment variable for the one command.
```

```quiz
id: t2p-counts-not-clocks
question: "Two runs of the same `git status` give noticeably different region timings. Which part of the trace is worth comparing between runs?"
options:
  - id: a
    text: "The data events — counts such as `refresh/sum_lstat`, `directories-visited` and `paths-visited` — which depend on the work, not on the machine's mood"
    correct: true
  - id: b
    text: "The `t_abs` column, which is measured from a fixed epoch and so is comparable"
  - id: c
    text: "Nothing; a perf trace is only meaningful as an average over many runs"
  - id: d
    text: "The number of region events, which is fixed for a given command"
explanation: |
  Durations move with cache state, load and the filesystem, so a single pair of numbers rarely means anything. The counts do not: one lstat per tracked file, one visit per directory in the walk, one path per entry considered. They tell you the size of the job, and they are what a change in configuration actually changes — turning untracked files off takes the directory walk out of the trace altogether rather than merely making it faster. Region counts are not fixed either: an index that needs writing back adds a region that a second run may not have.
```

```quiz
id: t2p-process-tree
question: "A traced `git fetch` writes six files into the trace directory, and two different processes each report starting a child with id 0. What does that mean?"
options:
  - id: a
    text: "Child ids are numbered per process, so the two zeroes are different children; the session id, which appends the child's id to its parent's after a slash, is what reconstructs the tree"
    correct: true
  - id: b
    text: "The same child was started twice, once by each parent, and the id identifies the program"
  - id: c
    text: "One of the two is a retry after the first child failed, which the exit code would confirm"
  - id: d
    text: "Child id 0 always means the transport process, which both `fetch` and `upload-pack` share"
explanation: |
  Each process counts its own children from zero, so `fetch` has children 0 to 3 and `upload-pack` has a child 0 of its own — the `pack-objects` that builds the pack. The relationship is in the session id, which is a timestamp, a host hash and a process id, with each child's id appended to its parent's after a slash; counting the slashes gives the depth, and indenting by it prints the tree. Note also that six processes can produce seven `exit` events: `git maintenance --detach` forks a worker that inherits both the trace file and the session id of its parent.
```
