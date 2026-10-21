---
id: caches-and-artifacts
title: "Caches and artifacts"
summary: "Two jobs share no filesystem, so anything one of them produces has to be handed over through a service. There are two such services and they are not the same: an artifact store, which keeps a named thing you ask it to keep, and a cache, which keeps a keyed thing it may or may not still have. This lesson runs both of them as the HTTP requests they are — three to upload an artifact, three to fetch it back, four to miss, fill and reuse a cache — and then takes each server away to show which half of a pipeline is allowed to notice."
minutes: 110
objectives:
  - "Name the variables a runner puts in a job's environment for artifact and cache storage, and which of them exist only when an artifact server is running"
  - "Perform an artifact upload and download as plain HTTP, and read the run id, the artifact name and the item path out of the results"
  - "Hand a built file from one job to another in the same run, and say why a file left in the workspace could not have done it"
  - "Key a cache on the hash of a lock file, and account for a miss, a hit and a key that changed"
  - "State the contract that separates the two: a cache that is gone costs time, an artifact store that is gone is a failed job"
  - "Find the cache store and the artifact directory on disk, and the options that move, disable or re-point them"
sources:
  - title: "Storing and sharing data from a workflow"
    url: https://docs.github.com/en/actions/using-workflows/storing-workflow-data-as-artifacts
  - title: "Caching dependencies to speed up workflows"
    url: https://docs.github.com/en/actions/using-workflows/caching-dependencies-to-speed-up-workflows
  - title: "act user guide"
    url: https://nektosact.com/
resources:
  - title: "actions/upload-artifact"
    url: https://github.com/actions/upload-artifact
    kind: tool
    note: "The real client for the requests this lesson sends by hand, with the inputs it accepts."
  - title: "actions/cache"
    url: https://github.com/actions/cache
    kind: tool
    note: "The restore-and-save pair, and the rules it applies to keys and restore-keys."
  - title: "act: usage and flags"
    url: https://nektosact.com/usage/index.html
    kind: tool
    note: "`--artifact-server-path`, `--cache-server-path` and `--no-cache-server`."
---

## What a run offers to keep things in

```console runnable
$ act push --job servers --artifact-server-path ../artifacts 2>/dev/null | grep "| "
[keep/servers] ⭐ Run Main env | grep "^ACTIONS_\|^GITHUB_RUN_ID" | sed "s/TOKEN=.*/TOKEN=<set>/" | sort
[keep/servers]   | ACTIONS_CACHE_URL=http://172.19.0.3:44639/fe2f1007e8d0f2ff2aafc88650e0a8d0/
[keep/servers]   | ACTIONS_RESULTS_URL=http://172.19.0.3:34567/
[keep/servers]   | ACTIONS_RUNTIME_TOKEN=<set>
[keep/servers]   | ACTIONS_RUNTIME_URL=http://172.19.0.3:34567/
[keep/servers]   | GITHUB_RUN_ID=1
[keep/servers]   ✅  Success - Main env | grep "^ACTIONS_\|^GITHUB_RUN_ID" | sed "s/TOKEN=.*/TOKEN=<set>/" | sort [2.687042ms]

$ act push --job servers 2>/dev/null | grep "| "
[keep/servers] ⭐ Run Main env | grep "^ACTIONS_\|^GITHUB_RUN_ID" | sed "s/TOKEN=.*/TOKEN=<set>/" | sort
[keep/servers]   | ACTIONS_CACHE_URL=http://172.19.0.3:35791/00283d2e45794e9455f9085c126e8419/
[keep/servers]   | GITHUB_RUN_ID=1
[keep/servers]   ✅  Success - Main env | grep "^ACTIONS_\|^GITHUB_RUN_ID" | sed "s/TOKEN=.*/TOKEN=<set>/" | sort [2.231541ms]
```

The last lesson ended with two jobs that could not pass a file between them, and the reason was that they had no filesystem in common. What they do have in common is a **run**, and a run offers services. This job prints the part of its environment that names them.

With an artifact server running there are four variables. `ACTIONS_RUNTIME_URL` and `ACTIONS_RESULTS_URL` are the artifact server, addressed two ways — the older endpoints and the newer ones. `ACTIONS_RUNTIME_TOKEN` is the credential those endpoints accept, printed here as `<set>` because a token is not a thing to put in a log. `ACTIONS_CACHE_URL` is a different server with a different port.

Run the same job with no `--artifact-server-path` and three of the four are gone. Only the cache server is left, because act starts that one always and the artifact server only when you give it somewhere to write. On GitHub all four are always set, and a workflow has no way to tell they are services at all — it calls an action, and the action reads these variables. Here you can see what the action would have found.

Two more things to notice. `GITHUB_RUN_ID` is `1`, and it will be `1` in every local run; the number matters in a moment. And the cache server's port is different in the two runs, because it is chosen when the run starts — nothing here is a fixed address you could write into a workflow.

## An upload is three requests

```console runnable
$ sed -n "/upload:/,/artifact.sh/p" .github/workflows/keep.yml
  upload:
    runs-on: ubuntu-latest
    steps:
      - run: echo "the built program" > app.bin; wc -c < app.bin
      - run: sh $LAB/tools/artifact.sh upload app app.bin

$ act push --job upload --artifact-server-path ../artifacts 2>/dev/null | grep -E "\| |Job "
[keep/upload]   | 18
[keep/upload]   | POST   the container for app
[keep/upload]   |        {"fileContainerResourceUrl":"<server>/upload/1"}
[keep/upload]   | PUT    app.bin into it, 18 bytes
[keep/upload]   |        {"message":"success"}
[keep/upload]   | PATCH  the size, to finish it
[keep/upload]   |        {"message":"success"}
[keep/upload] 🏁  Job succeeded
```

The `upload` job writes a file and hands it to `tools/artifact.sh`, a twenty-line script in the lab that does what `actions/upload-artifact` does, with the requests written out instead of compiled into JavaScript. One run of it, and the whole protocol is on the screen:

- **`POST`** to the run's artifacts endpoint, with a type and a name, which creates a container and answers with the URL to put things in. The name — `app` — is the only label the artifact will ever have.
- **`PUT`** the bytes to that URL, with the file's path inside the artifact given as `itemPath` and a `Content-Range` header saying which bytes of how many these are. That header is why a large artifact can go up in pieces.
- **`PATCH`** the artifacts endpoint with the total size, which closes the container. Until that happens the artifact is not finished, and an interrupted job leaves one that nobody can download.

The replies are `{"message":"success"}` twice, and before them the container URL. The address has been replaced with `<server>` in this output because it has a different port every run.

No part of this is special to act. The real action sends the same three requests, to a server GitHub runs rather than one on your machine, with retries and parallel chunks and a progress bar on top. It is a JavaScript action, so it needs a Node interpreter in the image — the one the last lesson watched act look for and not find.

## Where it landed

```console runnable
$ find ../artifacts | sort
../artifacts
../artifacts/1
../artifacts/1/app
../artifacts/1/app/app.bin

$ cat ../artifacts/1/app/app.bin
the built program
```

`--artifact-server-path ../artifacts` was a directory, and now there is something in it: `1/app/app.bin`.

Read that path from the left. `1` is `GITHUB_RUN_ID` — artifacts belong to a run, not to a repository and not to a job. `app` is the artifact's name, the one the `POST` chose. `app.bin` is the item path inside it, which is why an artifact can hold a whole directory and still be fetched by one name.

The file is readable from outside any job, with `cat`, immediately. That is the difference from everything in the previous lesson: a job's workspace was a place the run took away, and this is a place the run wrote to on purpose.

## And a download is three more

```console runnable
$ act push --job fetch --artifact-server-path ../artifacts 2>/dev/null | grep -E "\| |Job "
[keep/upload]   | 18
[keep/upload]   | POST   the container for app
[keep/upload]   |        {"fileContainerResourceUrl":"<server>/upload/1"}
[keep/upload]   | PUT    app.bin into it, 18 bytes
[keep/upload]   |        {"message":"success"}
[keep/upload]   | PATCH  the size, to finish it
[keep/upload]   |        {"message":"success"}
[keep/upload] 🏁  Job succeeded
[keep/fetch ] ⭐ Run Main echo "this workspace holds $(ls -A | wc -l) files"
[keep/fetch ]   | this workspace holds 0 files
[keep/fetch ]   ✅  Success - Main echo "this workspace holds $(ls -A | wc -l) files" [2.458625ms]
[keep/fetch ]   | GET    what this run has
[keep/fetch ]   |        {"count":1,"value":[{"name":"app","fileContainerResourceUrl":"<server>/download/1"}]}
[keep/fetch ]   | GET    the container for app
[keep/fetch ]   |        <server>/download/1
[keep/fetch ]   | GET    what is in it
[keep/fetch ]   |        {"value":[{"path":"app/app.bin","itemType":"file","contentLocation":"<server>/artifact/1/app/app.bin"}]}
[keep/fetch ]   | GET    app.bin itself
[keep/fetch ]   |        18 bytes written to app.bin
[keep/fetch ]   | app.bin
[keep/fetch ]   | the built program
[keep/fetch ] 🏁  Job succeeded
```

`fetch` needs `upload`, so asking for `fetch` runs both, and the two jobs are in the same run — that is the whole precondition. Read the second job's log from the top.

Its workspace holds **0 files**. Nothing carried over; the file the first job built is not here, exactly as the last lesson proved it would not be. Then three requests get it:

- **`GET`** the run's artifacts endpoint, which lists what the run has: `{"count":1,"value":[{"name":"app",…}]}`. A job can discover the artifacts of its own run without being told.
- **`GET`** the container, asking for `itemPath=app`, which lists the items: one file, `app/app.bin`, with the URL to fetch it from.
- **`GET`** that URL, which is the bytes. Eighteen of them, written to `app.bin` in a workspace that was empty a moment ago.

`ls -A` then shows the file, and `cat` shows the line the other job built. The handover that lesson 212 said had to be deliberate is these three requests, or the action that sends them for you. Note what travelled: not a filesystem, not a path, but a name and an HTTP conversation.

## The same name, the same run

```console runnable
$ act push --job upload --artifact-server-path ../artifacts 2>/dev/null | grep -E "PUT|Job "
[keep/upload]   | PUT    app.bin into it, 18 bytes
[keep/upload] 🏁  Job succeeded

$ find ../artifacts -type f | sort
../artifacts/1/app/app.bin
```

Run `upload` again and the second upload succeeds, and `find` shows exactly one file. Nothing was added, because the run id is still `1` and the name is still `app`: the second run wrote into the same container as the first.

That is a local artefact of act, and it is worth knowing in both directions. Locally, uploads accumulate under `<run id>/<name>/`, and because every run is run `1`, an artifact from an hour ago is still sitting where a fresh run expects to write — stale output that looks like a successful fetch. Clear the directory between runs when that matters.

On GitHub the number is different every time, so artifacts never collide between runs; what collides there is the *name* within one run, and the current major version of the upload action refuses a name that run has already used rather than merging into it. Either way, the thing to carry is that an artifact is addressed by run and name, and that neither of those is the file's path.

## A key, and what it is made of

```console runnable
$ act push --job keyed --artifact-server-path ../artifacts 2>/dev/null | grep "says"
[keep/keyed] ⭐ Run Main echo "hashFiles says []"
[keep/keyed]   | hashFiles says []
[keep/keyed]   ✅  Success - Main echo "hashFiles says []" [66.590167ms]
[keep/keyed] ⭐ Run Main echo "sha256sum says [$(sha256sum $LAB/deps.lock | cut -c1-12)]"
[keep/keyed]   | sha256sum says [506190a0f9d2]
[keep/keyed]   ✅  Success - Main echo "sha256sum says [$(sha256sum $LAB/deps.lock | cut -c1-12)]" [1.992833ms]
```

A cache is not addressed by a name. It is addressed by a **key** you compute, and the usual way to compute one is to hash the file that decides what the cached thing contains — a lock file, which changes when and only when the dependency tree changes.

The workflow expression for that is `hashFiles`, and here it says nothing at all. The empty brackets are not an error: `hashFiles` globs inside the workspace, the workspace is empty because no step checked anything out, and the hash of no files is the empty string. Look at the first log line again and you can see the expression was already gone before the step ran — act substituted it and handed the shell `echo "hashFiles says []"`. Expressions are the runner's work, not the shell's, which is [[github-actions]]'s subject.

So this lab hashes a file it can actually reach, with `sha256sum` and the first twelve characters, and gets `506190a0f9d2`. A key is just a string, and any string your job can compute before it needs the cache will do.

## A cold cache

```console runnable
$ sed -n "/warm:/,/cache.sh save/p" .github/workflows/keep.yml
  warm:
    runs-on: ubuntu-latest
    steps:
      - run: echo "this workspace holds $(ls -A | wc -l) files"
      - run: sh $LAB/tools/cache.sh restore deps $LAB/deps.lock tree.txt
      - run: |
          if [ -s tree.txt ]; then
            echo "reusing the tree"
          else
            echo "resolving the tree"
            sed "s/ /==/" $LAB/deps.lock > tree.txt
          fi
          cat tree.txt
      - run: sh $LAB/tools/cache.sh save deps $LAB/deps.lock tree.txt

$ rm -rf ~/.cache/actcache

$ ls ~/.cache/actcache 2>&1
ls: cannot access '/home/learner/.cache/actcache': No such file or directory

$ act push --job warm --artifact-server-path ../artifacts 2>/dev/null | grep -E "\| |Job "
[keep/warm] ⭐ Run Main echo "this workspace holds $(ls -A | wc -l) files"
[keep/warm]   | this workspace holds 0 files
[keep/warm]   ✅  Success - Main echo "this workspace holds $(ls -A | wc -l) files" [1.841416ms]
[keep/warm]   | key    deps-506190a0f9d2
[keep/warm]   |        miss: the server has nothing under that key
[keep/warm]   | resolving the tree
[keep/warm]   | left==1.0
[keep/warm]   | right==2.0
[keep/warm]   | middle==3.1
[keep/warm]   | key    deps-506190a0f9d2
[keep/warm]   |        saved: 33 bytes as cache 1
[keep/warm] 🏁  Job succeeded
```

The `warm` job is the pattern every cached pipeline uses, in four steps: say what the workspace has, try to restore, do the work if the restore did not provide it, save the result.

With the cache store deleted, the first run says it all:

- the workspace holds `0` files, as always;
- the key is `deps-506190a0f9d2`, and the server has **nothing** under it. A miss is a `204 No Content` with an empty body, and the script's job is to report it and carry on;
- so the work happens: the tree is resolved and written;
- and the save does the rest of the protocol — ask whether the key is taken, reserve it, `PATCH` the bytes, `POST` the size to commit it — and reports `saved: 33 bytes as cache 1`.

The job succeeded. Nothing in it depended on the cache existing, which is the only way a cache step is allowed to be written.

## A warm one, and then a changed key

```console runnable
$ act push --job warm --artifact-server-path ../artifacts 2>/dev/null | grep -E "\| |Job "
[keep/warm] ⭐ Run Main echo "this workspace holds $(ls -A | wc -l) files"
[keep/warm]   | this workspace holds 0 files
[keep/warm]   ✅  Success - Main echo "this workspace holds $(ls -A | wc -l) files" [2.018042ms]
[keep/warm]   | key    deps-506190a0f9d2
[keep/warm]   |        hit: 33 bytes restored to tree.txt
[keep/warm]   | reusing the tree
[keep/warm]   | left==1.0
[keep/warm]   | right==2.0
[keep/warm]   | middle==3.1
[keep/warm]   | key    deps-506190a0f9d2
[keep/warm]   |        the server already has that key, leaving it alone
[keep/warm] 🏁  Job succeeded

$ sed -i "s/left 1.0/left 1.1/" ../deps.lock

$ act push --job warm --artifact-server-path ../artifacts 2>/dev/null | grep -E "\| |Job "
[keep/warm] ⭐ Run Main echo "this workspace holds $(ls -A | wc -l) files"
[keep/warm]   | this workspace holds 0 files
[keep/warm]   ✅  Success - Main echo "this workspace holds $(ls -A | wc -l) files" [1.810208ms]
[keep/warm]   | key    deps-e029664782a5
[keep/warm]   |        miss: the server has nothing under that key
[keep/warm]   | resolving the tree
[keep/warm]   | left==1.1
[keep/warm]   | right==2.0
[keep/warm]   | middle==3.1
[keep/warm]   | key    deps-e029664782a5
[keep/warm]   |        saved: 33 bytes as cache 2
[keep/warm] 🏁  Job succeeded
```

The same job again, with nothing else changed. The workspace is still empty — it is a new one — and the restore is now a **hit**: thirty-three bytes land in `tree.txt`, the build step sees a non-empty file and says `reusing the tree`, and the save step asks first, finds the key already there, and leaves it alone.

That last detail is the real action's behaviour too, and for a better reason than politeness: GitHub answers an attempt to reserve an existing key with a conflict, so a workflow that saves unconditionally logs a failure it does not care about on every warm run. Ask, then save.

Then edit the lock file — one version number — and run it a third time. The key is now `deps-e029664782a5`, the server has nothing under *that*, and the job resolves the tree again and saves it as a second entry. Nothing was invalidated, nothing was deleted, nothing was overwritten: the old key still has its old content, and simply nobody asks for it any more. That is what makes a hashed key safe. It also means a cache store grows, which is why GitHub evicts by age and total size, and why a key that includes something volatile — a timestamp, a commit sha — is a cache that never hits.

A cache is a bet that recomputing is more expensive than storing. The three runs here cost almost nothing either way; a dependency tree, a compiler's incremental state or a container layer is where the bet pays.

## What happens when there is no server

```console runnable
$ act push --job warm --artifact-server-path ../artifacts --no-cache-server 2>/dev/null | grep -E "\| |Job "
[keep/warm] ⭐ Run Main echo "this workspace holds $(ls -A | wc -l) files"
[keep/warm]   | this workspace holds 0 files
[keep/warm]   ✅  Success - Main echo "this workspace holds $(ls -A | wc -l) files" [1.91ms]
[keep/warm]   | key    deps-e029664782a5
[keep/warm]   |        no cache server: nothing to restore
[keep/warm]   | resolving the tree
[keep/warm]   | left==1.1
[keep/warm]   | right==2.0
[keep/warm]   | middle==3.1
[keep/warm]   | key    deps-e029664782a5
[keep/warm]   |        no cache server: nothing to save
[keep/warm] 🏁  Job succeeded

$ act push --job upload 2>/dev/null | grep -E "\| |exitcode|Job "
[keep/upload]   | 18
[keep/upload]   | no artifact server: nothing to upload to
[keep/upload] 🏁  Job failed
```

Here is the difference between the two services, stated as two runs.

`--no-cache-server` takes the cache away. `ACTIONS_CACHE_URL` is not in the environment at all, the script notices and says `no cache server: nothing to restore`, the job resolves the tree itself, the save says `nothing to save` — and the job **succeeds**. The pipeline lost some seconds and nothing else. That is the contract: a cache is an optimisation, and every step that touches one has to work when it is missing, empty, stale or half the size it was. A workflow that fails because a cache missed is broken, not unlucky.

Take the artifact server away instead and the upload job **fails**. There is no fallback to write, no sensible way to continue: the job's output was supposed to leave the job, and it cannot. The script exits 1, the step is a failure, and the run is a failure. That is also the contract, and it is the opposite one. An artifact is a deliverable; if you could shrug it off you would not have uploaded it.

Keep the two apart when you read somebody's pipeline. A step that caches is allowed to be best-effort and should never be load-bearing. A step that uploads is load-bearing and should never be best-effort. [[delivery]] takes the second half further, since what a release publishes is an artifact that somebody downstream is waiting for.

## Where the cache lives, and what the options say

```console runnable
$ find ~/.cache/actcache | sort
/home/learner/.cache/actcache
/home/learner/.cache/actcache/bolt.db
/home/learner/.cache/actcache/cache
/home/learner/.cache/actcache/cache/01
/home/learner/.cache/actcache/cache/01/1
/home/learner/.cache/actcache/cache/02
/home/learner/.cache/actcache/cache/02/2
/home/learner/.cache/actcache/cache/tmp

$ ls -A
.env
.git
.github
.gitignore

$ act --help | grep -E "artifact-server-path|artifact-server-port|cache-server-path|no-cache-server"
      --artifact-server-path string                       Defines the path where the artifact server stores uploads and retrieves downloads from. If not specified the artifact server will not start.
      --artifact-server-port string                       Defines the port where the artifact server listens. (default "34567")
      --cache-server-path string                          Defines the path where the cache server stores caches. (default "/home/learner/.cache/actcache")
      --no-cache-server                                   Disable cache server
```

The cache store is `~/.cache/actcache`: a `bolt.db` holding the index — which keys exist, what they map to — and a `cache` directory holding the bytes, one numbered directory per entry. Two keys, two entries. Delete the directory and every cache misses once, which is exactly what a cold CI machine experiences and a useful thing to be able to cause on purpose.

And `ls -A` in the repository shows `.env`, `.git`, `.github`, `.gitignore`. Nothing else. Across every run in this lesson, nothing was written into the working tree: artifacts went to the directory given on the command line, caches went to the store, workspaces were made and taken away. A pipeline's state lives outside the checkout, and a repository that collects pipeline output is a repository with a mistake in it — one that `.gitignore` is usually hiding rather than fixing.

The four options are the whole local picture:

- `--artifact-server-path` — where uploads are stored and downloads are served from, and, in act's own words, if it is not specified the artifact server does not start at all. That is why three variables were missing in the first section.
- `--artifact-server-port` — a fixed `34567` by default, which is worth knowing when something else already has that port.
- `--cache-server-path` — the store, defaulting into `~/.cache`, which can be pointed at a scratch directory to make a run cold without deleting anything.
- `--no-cache-server` — no cache server, which is the switch that tells you whether your pipeline really tolerates a miss.

On a hosted runner none of these exist as options, because the servers are the platform's and you cannot move them. What does carry across is the shape: two stores, two contracts, one keyed and expendable, one named and owed. The next lesson adds a third thing a job can be given, with a contract stricter than either — secrets, which have to reach a step without reaching a log.

```task
id: keep-hand-it-over
title: Hand a file from one job to another
goal: |
  `~/lab/ci-fundamentals/handover` holds the lab: `work`, a clone whose workflow has an `upload` job that builds a file and uploads it, and a `fetch` job that needs it and downloads it again. The lab also has an empty `artifacts` directory.

  Run the second job — which runs the first too — with that directory serving as the artifact store, and record what happened. Write four files in the lab directory, not in the clone:

  - `where.txt`: the path of the uploaded file inside the artifact directory, with no leading `./`;
  - `count.txt`: how many files the artifact directory holds afterwards;
  - `empty.txt`: how many files the downloading job's workspace held before it downloaded anything, as digits only;
  - `got.txt`: the line that job printed out of the file it downloaded.
hints:
  - 'One act option both starts the artifact server and says where it keeps things.'
  - 'Keep the run in a log file; every answer is in it or in the artifact directory.'
  - '`find . -type f` from inside a directory prints paths relative to it, and `sed "s|^\./||"` removes the leading dot and slash.'
  - 'act prefixes a line a step printed with the job name and a bar, so a pattern that includes that bar will not also match the command that produced it.'
checks:
  - name: The artifact is addressed by run and name
    run: 'cd /home/learner/lab/ci-fundamentals/handover && cat where.txt'
    expect: "1/app/app.bin"
  - name: And there is exactly one of it
    run: 'cd /home/learner/lab/ci-fundamentals/handover && cat count.txt'
    expect: "1"
  - name: The second job started with nothing
    run: 'cd /home/learner/lab/ci-fundamentals/handover && cat empty.txt'
    expect: "0"
  - name: And ended up with the first job's work
    run: 'cd /home/learner/lab/ci-fundamentals/handover && cat got.txt'
    expect: "the built program"
setup: |
  KEEP_DIR=/home/learner/lab/ci-fundamentals/handover
  @include shared/keep-start.sh
solution: |
  K=/home/learner/lab/ci-fundamentals/handover
  cd $K/work
  act push --job fetch --artifact-server-path $K/artifacts 2>/dev/null > $K/run.log
  cd $K/artifacts
  find . -type f | sed "s|^\./||" > $K/where.txt
  find . -type f | wc -l > $K/count.txt
  grep "| this workspace holds" $K/run.log | sed "s/[^0-9]//g" > $K/empty.txt
  grep "| the built program" $K/run.log | sed "s/.*| //" > $K/got.txt
```

```task
id: keep-key-and-miss
title: Miss a cache, hit it, then change the key
goal: |
  `~/lab/ci-fundamentals/keyed` holds the same lab. Its `warm` job keys a cache on a hash of `deps.lock`, restores it, does the work only if the restore gave it nothing, and saves the result.

  Start with no cache store at all. Run that job, run it again unchanged, then change the lock file's first version — `left 1.0` becomes `left 1.1` — and run it a third time. Write four files in the lab directory:

  - `verdicts.txt`: what the restore step said each time, one word per line, in order;
  - `work.txt`: the first word of what the build step said each time, one per line, in order;
  - `keys.txt`: how many distinct cache keys the three runs used;
  - `entries.txt`: how many entries the cache store holds at the end.
hints:
  - 'The cache store is under `~/.cache`, act names it after itself, and act''s own help prints the path.'
  - 'Give each run its own log file before you start grepping them.'
  - 'A step''s output carries act''s bar prefix; the script that produced it does not. Match the bar and you will not match the script.'
  - 'The store keeps one numbered directory per entry, two levels below `cache`.'
checks:
  - name: Nothing, then something, then nothing again
    run: 'cd /home/learner/lab/ci-fundamentals/keyed && paste -sd, verdicts.txt'
    expect: "miss,hit,miss"
  - name: The work was skipped exactly once
    run: 'cd /home/learner/lab/ci-fundamentals/keyed && paste -sd, work.txt'
    expect: "resolving,reusing,resolving"
  - name: One key for the old lock file, one for the new
    run: 'cd /home/learner/lab/ci-fundamentals/keyed && cat keys.txt'
    expect: "2"
  - name: And the old entry was kept, not replaced
    run: 'cd /home/learner/lab/ci-fundamentals/keyed && cat entries.txt'
    expect: "2"
setup: |
  KEEP_DIR=/home/learner/lab/ci-fundamentals/keyed
  @include shared/keep-start.sh
solution: |
  C=/home/learner/lab/ci-fundamentals/keyed
  cd $C/work
  rm -rf ~/.cache/actcache
  act push --job warm --artifact-server-path $C/artifacts 2>/dev/null > $C/one.log
  act push --job warm --artifact-server-path $C/artifacts 2>/dev/null > $C/two.log
  sed -i "s/left 1.0/left 1.1/" $C/deps.lock
  act push --job warm --artifact-server-path $C/artifacts 2>/dev/null > $C/three.log
  rm -f $C/verdicts.txt $C/work.txt
  for f in one two three; do
    grep -o "| *miss:\|| *hit:" $C/$f.log | head -1 | tr -d "| :" >> $C/verdicts.txt
    grep -o "| resolving the tree\|| reusing the tree" $C/$f.log | head -1 | cut -d" " -f2 >> $C/work.txt
  done
  grep -h -o "deps-[0-9a-f]*" $C/one.log $C/two.log $C/three.log | sort -u | wc -l > $C/keys.txt
  find ~/.cache/actcache/cache -mindepth 2 -maxdepth 2 -type f | wc -l > $C/entries.txt
```

```task
id: keep-take-the-server-away
title: Take each server away and see which job minds
goal: |
  `~/lab/ci-fundamentals/gone` holds the same lab.

  Run the `warm` job with an artifact server but with the cache server switched off, and run the `upload` job with no artifact server at all. Write four files in the lab directory:

  - `cachejob.txt`: the one-word verdict act gave the cache run's job;
  - `cachesaid.txt`: what that run's restore step said, with act's prefix and leading spaces removed;
  - `uploadjob.txt`: the one-word verdict act gave the upload run's job;
  - `status.txt`: act's own exit status for the upload run.
hints:
  - 'One act option disables the cache server; the artifact server needs no disabling, since it only starts when you give it a path.'
  - 'act ends a job with a line that holds a flag and one of two words.'
  - 'Save an exit status with `echo $?` on the line straight after the command, before anything else overwrites it.'
  - '`sed "s/.*|  *//"` drops act''s prefix and whatever spaces follow it.'
checks:
  - name: A pipeline survives a missing cache
    run: 'cd /home/learner/lab/ci-fundamentals/gone && cat cachejob.txt'
    expect: "succeeded"
  - name: Having been told there was none
    run: 'cd /home/learner/lab/ci-fundamentals/gone && cat cachesaid.txt'
    expect: "no cache server: nothing to restore"
  - name: But not a missing artifact store
    run: 'cd /home/learner/lab/ci-fundamentals/gone && cat uploadjob.txt'
    expect: "failed"
  - name: Which act reports as a failed run
    run: 'cd /home/learner/lab/ci-fundamentals/gone && cat status.txt'
    expect: "1"
setup: |
  KEEP_DIR=/home/learner/lab/ci-fundamentals/gone
  @include shared/keep-start.sh
solution: |
  G=/home/learner/lab/ci-fundamentals/gone
  cd $G/work
  act push --job warm --artifact-server-path $G/artifacts --no-cache-server > $G/cache.log 2>&1
  act push --job upload > $G/upload.log 2>&1
  echo $? > $G/status.txt
  grep -o "Job succeeded\|Job failed" $G/cache.log | head -1 | cut -d" " -f2 > $G/cachejob.txt
  grep -o "Job succeeded\|Job failed" $G/upload.log | head -1 | cut -d" " -f2 > $G/uploadjob.txt
  grep "no cache server: nothing to restore" $G/cache.log | sed "s/.*|  *//" > $G/cachesaid.txt
```

```task
id: keep-where-state-lives
title: Account for where a run's state is kept
goal: |
  `~/lab/ci-fundamentals/stores` holds the same lab, and a `servers` job that prints the parts of its environment that name the two services.

  Run that job twice — once with the lab's `artifacts` directory as the artifact store, once with no artifact server — then run the `upload` job with the store, and write four files in the lab directory:

  - `with.txt`: how many variables beginning with `ACTIONS_` the first run printed;
  - `without.txt`: how many the second run printed;
  - `store.txt`: the default cache store path, taken from act's own help;
  - `clean.txt`: everything in the clone afterwards, one entry per line, including the hidden ones.
hints:
  - 'The variables are printed one per line, each carrying act''s bar prefix; count the lines that have both the bar and the prefix you are looking for.'
  - '`act --help` prints each option with its default in brackets at the end.'
  - '`sed "s/.*(default \"//;s/\").*//"` is one way to keep only what was inside those brackets.'
  - '`ls -A` lists hidden entries without the two directory dots.'
checks:
  - name: Four services' worth of variables with a server
    run: 'cd /home/learner/lab/ci-fundamentals/stores && cat with.txt'
    expect: "4"
  - name: And only the cache without one
    run: 'cd /home/learner/lab/ci-fundamentals/stores && cat without.txt'
    expect: "1"
  - name: The cache store is outside the repository
    run: 'cd /home/learner/lab/ci-fundamentals/stores && cat store.txt'
    expect: "/home/learner/.cache/actcache"
  - name: And nothing a run did reached the working tree
    run: 'cd /home/learner/lab/ci-fundamentals/stores && paste -sd, clean.txt'
    expect: ".env,.git,.github,.gitignore"
setup: |
  KEEP_DIR=/home/learner/lab/ci-fundamentals/stores
  @include shared/keep-start.sh
solution: |
  T=/home/learner/lab/ci-fundamentals/stores
  cd $T/work
  act push --job servers --artifact-server-path $T/artifacts 2>/dev/null > $T/with.log
  act push --job servers 2>/dev/null > $T/without.log
  act push --job upload --artifact-server-path $T/artifacts 2>/dev/null > $T/upload.log
  grep -c "| ACTIONS_" $T/with.log > $T/with.txt
  grep -c "| ACTIONS_" $T/without.log > $T/without.txt
  act --help | grep "cache-server-path" | sed "s/.*(default \"//;s/\").*//" > $T/store.txt
  ls -A > $T/clean.txt
```

```quiz
id: keep-two-contracts
question: "A pipeline job restores a cache, builds, and saves the cache again. One morning the cache store has been emptied and the job fails on its restore step. What is wrong?"
options:
  - id: a
    text: "The job: a cache is an optimisation, so every step that touches one has to work when it is missing, empty or stale"
    correct: true
  - id: b
    text: "The cache store, which should have been pruned by key rather than emptied"
  - id: c
    text: "The key, which must have been computed from something that changed overnight"
  - id: d
    text: "Nothing: a restore step is expected to fail on a cold cache, and the next run will pass"
explanation: |
  A cache is a bet that recomputing something is more expensive than storing it, and the bet has to be allowed to lose. Stores get emptied, entries get evicted by age or total size, a new key has never been seen before, and a machine that has never run the pipeline starts cold every time — so a miss is a normal outcome, not an error. The contract is that the job does the work itself when the restore gives it nothing, which is why the real restore action reports a miss as an output rather than as a failure. An artifact store is the opposite contract: a job uploads because something downstream is waiting for the result, there is no local fallback for that, and a failed upload has to fail the job. Read somebody's pipeline with the two kept apart — a step that caches should never be load-bearing, and a step that uploads should never be best-effort.
```

```quiz
id: keep-addressed-by-run
question: "A local runner is pointed at an empty directory as its artifact store. After one run that uploads an artifact named `app`, the directory holds `1/app/app.bin`. What does the leading `1` mean?"
options:
  - id: a
    text: "The run id: an artifact belongs to a run, so a second run with the same id would write into the same place"
    correct: true
  - id: b
    text: "The number of this artifact within the run, assigned in upload order"
  - id: c
    text: "The attempt number, which increases when a failed job is re-run"
  - id: d
    text: "The job's position in the dependency graph, so later jobs get higher numbers"
explanation: |
  An artifact is addressed by the run that produced it and the name the upload chose — not by the file's path, and not by the job. That is what makes the handover between jobs possible: a later job in the same run asks the artifact endpoint what this run has, gets the name back, and fetches the item path inside it. It is also the one place a local runner differs in a way that can mislead you, because locally the run id is always the same small number, so yesterday's artifact is still sitting exactly where today's run expects to write and a stale file can look like a successful download. On the hosted service every run gets its own id, so artifacts never collide between runs; what collides there is a name reused within one run, which the current upload action refuses outright. Clear the local store between runs when freshness matters.
```

```quiz
id: keep-hashfiles-empty
question: "A workflow sets a cache key from `${{ hashFiles('deps.lock') }}` and the key comes out with nothing where the hash should be, although `deps.lock` is in the repository. What is the most likely cause?"
options:
  - id: a
    text: "Nothing had checked the repository out, so the pattern matched no files in the workspace and the hash of no files is the empty string"
    correct: true
  - id: b
    text: "The expression needs the file's absolute path, since it is evaluated before the job has a working directory"
  - id: c
    text: "The function only accepts a glob, so a plain filename never matches"
  - id: d
    text: "The runner masked the value, because a file hash is treated as potentially sensitive"
explanation: |
  The function globs inside the job's workspace, and a workspace starts empty — it is a directory the runner makes, not your checkout — so a workflow that has not yet checked anything out hashes nothing and gets the empty string back. No error is raised, which is the dangerous part: the key is still a valid key, every run computes the same one, and the cache hits forever while the thing it holds goes stale. The same shape of mistake happens with a path that is right relative to the repository but wrong relative to the workspace. Two habits avoid it: put the restore step after the checkout, and look at the key the run actually logged rather than the expression you wrote. It is also worth remembering that expressions are the runner's work and not the shell's — the step receives a command with the value already substituted, which is why an empty hash leaves no trace of the function in the log at all.
```

```quiz
id: keep-what-the-server-provides
question: "A job prints its environment and finds no variable naming an artifact server, although the same workflow uploads artifacts successfully on the hosted service. What follows?"
options:
  - id: a
    text: "No artifact server is running for this run, so the upload action has no address to send its requests to and the step will fail"
    correct: true
  - id: b
    text: "The upload will fall back to writing into the workspace, where a later job can pick it up"
  - id: c
    text: "The variables are hidden from `env` for security, and the action reads them through a different channel"
  - id: d
    text: "Artifacts are written straight to disk, and the variables matter only for downloads"
explanation: |
  Uploading an artifact is an HTTP conversation with a server the run provides: one request to create a container under the run and the artifact's name, one or more to send the bytes with a content range, and one to commit the total size. The action is a client, and it finds the server's address and a per-run token in its environment. Take the server away and there is nothing for the client to do — no fallback, no local directory that the next job would know to look in, since the next job has a different filesystem. The cache server is the interesting contrast: it is addressed the same way, through a variable, and a step that cannot reach it is supposed to carry on regardless. So the same question — is the service there? — has two correct answers depending on which service you are asking about, and a pipeline that confuses them either fails for no reason or silently fails to deliver.
```
