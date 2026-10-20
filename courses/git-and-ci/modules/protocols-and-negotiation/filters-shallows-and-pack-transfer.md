---
id: filters-shallows-and-pack-transfer
title: "Filters, shallow boundaries and pack transfer"
summary: "Two ways to ask for less than everything: a filter leaves objects out of the pack, and a depth leaves history out. This lesson reads both in the packet trace — `filter blob:none`, `deepen`, `shallow-info`, `unshallow` — counts exactly what arrives in each case, watches a missing object get backfilled from the promisor remote, and reads the side-band channels the pack travels on."
minutes: 110
objectives:
  - "Fetch with `--filter=blob:none` and count what the pack contains"
  - "Find `filter` in the `command=fetch` request and recognise the two warnings a filter can produce"
  - "Explain the `promisor` and `partialclonefilter` settings a filtered fetch writes, and watch a lazy backfill"
  - "Compare `blob:none`, `blob:limit` and `tree:0` by object count"
  - "Read `deepen`, `shallow-info`, `shallow` and `unshallow` in a shallow clone and a deepening fetch"
  - "Use `git fetch --unshallow` and show the boundary file is gone"
  - "Name the three side-band channels and point at pack data and progress in a trace"
sources:
  - title: "git-rev-list(1), --filter"
    url: https://git-scm.com/docs/git-rev-list#Documentation/git-rev-list.txt---filterltfilter-specgt
  - title: "gitprotocol-v2(5), fetch command"
    url: https://git-scm.com/docs/gitprotocol-v2#_fetch
  - title: "gitprotocol-capabilities(5), side-band"
    url: https://git-scm.com/docs/gitprotocol-capabilities#_side_band_side_band_64k
  - title: "git-fetch(1), --depth and --deepen"
    url: https://git-scm.com/docs/git-fetch
resources:
  - title: "partial-clone design document"
    url: https://git-scm.com/docs/partial-clone
    kind: reference
    note: "Why a promisor remote exists and what a repository may leave out."
  - title: "shallow.txt in the Git sources"
    url: https://git-scm.com/docs/shallow
    kind: reference
    note: "The format of .git/shallow and the rules for grafting a boundary."
---

## A server that allows filtering

```console runnable
$ ls
full
srv.git

$ git -C srv.git config get uploadpack.allowFilter
true

$ git -C full log --oneline | head -3
2f13535 yard: the ledger
b72f264 yard: entry 8
d8cb441 yard: entry 7

$ git -C full rev-list --count HEAD
9

$ git -C full count-objects -v | sed -n "1p;3p"
count: 27
in-pack: 0

$ git -C full cat-file -s HEAD:ledger.md; git -C full cat-file -s HEAD:entry1.md
491
8
```

The lab is a bare repository with nine commits on `main` and an ordinary clone of it. Eight commits add a small file each; the ninth adds `ledger.md`, which is 491 bytes against the others' 8 — that difference is what a size filter will cut on. The full clone holds 27 objects: nine commits, nine trees, nine blobs.

One setting on the server matters. `uploadpack.allowFilter` is true here, and without it a filtered fetch is refused — quietly, as we will see. Hosting providers turn it on deliberately, because serving a filtered fetch costs the server more work than serving a whole pack.

## Leaving the blobs behind

```console runnable
$ git init -q -b main lean

$ git -C lean fetch --filter=blob:none ../srv.git main
From ../srv
 * branch            main       -> FETCH_HEAD

$ git -C lean count-objects -v | sed -n "3p"
in-pack: 18

$ git -C lean rev-list --count FETCH_HEAD
9

$ cat lean/.git/config
[core]
	repositoryformatversion = 1
	filemode = true
	bare = false
	logallrefupdates = true
[remote "../srv.git"]
	promisor = true
	partialclonefilter = blob:none

$ B=$(git -C full rev-parse HEAD:entry1.md); git -C lean cat-file -s "$B"
8

$ git -C lean count-objects -v | sed -n "3p;4p"
in-pack: 19
packs: 2
```

`--filter=blob:none` asks for the commits and trees and none of the file contents. Eighteen objects arrive instead of 27, and all nine commits are there — `git log` works, `git show --stat` does not have to guess, and nothing is lost that cannot be fetched later.

Look at what the fetch wrote into the configuration, because this is the part people miss. The repository format version has gone to 1, and the remote — named for the path it was fetched from — is now marked `promisor = true` with the filter recorded beside it. That pair is the promise: *objects may be missing here, and this remote will supply them on demand.*

Which is what the last two commands show. Asking for one of the missing blobs by name returns its size, and the object count has gone from 18 to 19 in a second pack. Git fetched exactly one object, in the background, because something needed it. [[sparse-and-partial]] is the module that lives in this behaviour; what matters here is that the filter is a protocol feature and the backfill is its consequence.

## Where the filter goes on the wire

```console runnable
$ git init -q -b main traced

$ GIT_TRACE_PACKET=1 git -C traced fetch -q --filter=blob:none ../srv.git main 2>&1 | sed "s/.*packet: *//" | grep "^fetch> " | sed -n "/command=fetch/,\$p"
fetch> command=fetch
fetch> agent=git/2.53.0-Linux
fetch> object-format=sha1
fetch> 0001
fetch> thin-pack
fetch> no-progress
fetch> ofs-delta
fetch> filter blob:none
fetch> want 2f135355ec909ba8b47bfc73cc9fdd7b878b5d26
fetch> done
fetch> 0000

$ git clone -q --filter=blob:none srv.git ignored
warning: --filter is ignored in local clones; use file:// instead.

$ git -C ignored count-objects -v | sed -n "1p;3p"
count: 27
in-pack: 0

$ git -C srv.git config set uploadpack.allowFilter false

$ git init -q -b main refused

$ git -C refused fetch --filter=blob:none ../srv.git main
warning: filtering not recognized by server, ignoring
From ../srv
 * branch            main       -> FETCH_HEAD

$ git -C refused count-objects -v | sed -n "3p"
in-pack: 27

$ git -C srv.git config set uploadpack.allowFilter true
```

In the request the filter is one pkt-line — `filter blob:none` — sitting with `thin-pack`, `no-progress` and `ofs-delta` in the arguments of `command=fetch`, before the `want`. That is the whole protocol change: a line in the request, and a server that honours it.

The two warnings are worth more than they look. A clone from a path does not use the protocol at all — it copies or hardlinks the object store, so there is nothing to filter, and Git says `--filter is ignored in local clones; use file:// instead` and gives you all 27 objects. And a server with `uploadpack.allowFilter` turned off does not fail the fetch: it says `filtering not recognized by server, ignoring` and sends everything. Both are warnings, both exit 0, and in both cases you get a full repository where you asked for a thin one. If a partial clone is part of your plan, measure the result rather than trusting the command line.

## By size, and by tree

```console runnable
$ git init -q -b main sized

$ git -C sized fetch -q --filter=blob:limit=256 ../srv.git main

$ git -C sized count-objects -v | sed -n "3p;4p"
in-pack: 26
packs: 1

$ git -C sized cat-file -s "$B"
8

$ git -C sized count-objects -v | sed -n "3p;4p"
in-pack: 26
packs: 1

$ L=$(git -C full rev-parse HEAD:ledger.md); git -C sized cat-file -s "$L"
491

$ git -C sized count-objects -v | sed -n "3p;4p"
in-pack: 27
packs: 2

$ git init -q -b main commitsonly

$ git -C commitsonly fetch -q --filter=tree:0 ../srv.git main

$ git -C commitsonly count-objects -v | sed -n "3p"
in-pack: 9

$ git -C commitsonly log --oneline -1 FETCH_HEAD
2f13535 yard: the ledger
```

`blob:limit=256` takes every blob under 256 bytes and leaves the bigger ones out: 26 objects, which is everything except `ledger.md`. Reading one of the small blobs needs no network — the count stays at 26 and the pack count at one. Reading the big one backfills it, and the second pack appears.

`tree:0` is the other extreme: nine objects, the commits alone, no trees and no blobs. It is what a tool wants when it only means to walk history — a `git log`, a bisect over commit metadata, a CI job that needs to know what changed but not what the files hold.

One asymmetry matters when you measure. A filtered fetch always keeps what it received as a pack, because a promisor pack needs its `.promisor` file beside it; an ordinary fetch of this size is exploded into loose objects instead, and its `in-pack:` stays at zero while `count:` holds the total. Read the line that applies, or a filter will look like it saved you everything.

The filters compose as you would expect, and the useful rule of thumb is to name what you intend to read. A repository fetched with `tree:0` cannot run `git diff` without a round trip per commit, which on a slow link is worse than having fetched the trees up front.

## Going shallow

```console runnable
$ GIT_TRACE_PACKET=1 git clone -q --depth=1 "file://$PWD/srv.git" tip 2>&1 | sed "s/.*packet: *//" | grep "^clone" | sed -n "/command=fetch/,\$p"
clone> command=fetch
clone> agent=git/2.53.0-Linux
clone> object-format=sha1
clone> 0001
clone> thin-pack
clone> no-progress
clone> include-tag
clone> ofs-delta
clone> deepen 1
clone> want 2f135355ec909ba8b47bfc73cc9fdd7b878b5d26
clone> want 2f135355ec909ba8b47bfc73cc9fdd7b878b5d26
clone> done
clone> 0000
clone< shallow-info
clone< shallow 2f135355ec909ba8b47bfc73cc9fdd7b878b5d26
clone< 0001
clone< packfile

$ git -C tip rev-list --count HEAD
1

$ git -C tip count-objects -v | sed -n "3p"
in-pack: 11

$ cat tip/.git/shallow
2f135355ec909ba8b47bfc73cc9fdd7b878b5d26

$ git -C tip log --oneline
2f13535 yard: the ledger

$ git -C tip log --oneline HEAD~1
fatal: ambiguous argument 'HEAD~1': unknown revision or path not in the working tree.
Use '--' to separate paths from revisions, like this:
'git <command> [<revision>...] -- [<file>...]'
```

A depth takes a different bite: all the objects of a few commits rather than some of the objects of all. The trace shows `deepen 1` in the request — the same place the filter sat — and two identical `want` lines, because the clone wants both `HEAD` and `refs/heads/main` and they resolve to the same commit; a `want` carries an object name, so the same name is sent twice.

The reply has a section the earlier lessons never produced: `shallow-info`, holding one `shallow` line with the object name of the commit the history is cut at, then `0001` and the `packfile`. The client writes that object name into `.git/shallow`, and that file is the whole mechanism — a list of commits whose parents are to be treated as if they did not exist. One commit is reachable, eleven objects are present (the commit, its tree and its nine blobs), and `HEAD~1` is not a revision this repository knows.

## Deepening

```console runnable
$ GIT_TRACE_PACKET=1 git -C tip fetch -q --deepen=2 2>&1 | sed "s/.*packet: *//" | grep "^fetch" | sed -n "/command=fetch/,\$p" | head -22
fetch> command=fetch
fetch> agent=git/2.53.0-Linux
fetch> object-format=sha1
fetch> 0001
fetch> thin-pack
fetch> no-progress
fetch> include-tag
fetch> ofs-delta
fetch> shallow 2f135355ec909ba8b47bfc73cc9fdd7b878b5d26
fetch> deepen 2
fetch> deepen-relative
fetch> want 2f135355ec909ba8b47bfc73cc9fdd7b878b5d26
fetch> have 2f135355ec909ba8b47bfc73cc9fdd7b878b5d26
fetch> 0000
fetch< acknowledgments
fetch< ACK 2f135355ec909ba8b47bfc73cc9fdd7b878b5d26
fetch< ready
fetch< 0001
fetch< shallow-info
fetch< shallow d8cb441e75f1c61b75253727da3423b2b4006a63
fetch< unshallow 2f135355ec909ba8b47bfc73cc9fdd7b878b5d26
fetch< 0001

$ git -C tip rev-list --count HEAD
3

$ cat tip/.git/shallow
d8cb441e75f1c61b75253727da3423b2b4006a63

$ git -C tip log --format="%h %s" --no-walk $(cat tip/.git/shallow)
d8cb441 yard: entry 7
```

`--deepen=2` says *two more than you have*, and the request proves the conversation is two-sided: the client sends `shallow 2f13535…`, the boundary it already holds, then `deepen 2` and `deepen-relative`. The server has to be told where the cut currently is to work out what to send.

The reply is the interesting half. `acknowledgments` first — a negotiation happens here too, since the client has a commit to offer — then `shallow-info` with two kinds of line: `shallow d8cb441…`, the new boundary, and `unshallow 2f13535…`, meaning *that commit is no longer a boundary, it now has its parents*. The client rewrites `.git/shallow` accordingly: three commits reachable, the boundary now at `yard: entry 7`.

A plain `--depth=N` on a shallow repository would be absolute — the newest N commits — where `--deepen=N` is relative to the boundary. Both exist because both questions get asked.

## Filling it in

```console runnable
$ GIT_TRACE_PACKET=1 git -C tip fetch -q --unshallow 2>&1 | sed "s/.*packet: *//" | grep "^fetch> " | sed -n "/command=fetch/,\$p" | head -14
fetch> command=fetch
fetch> agent=git/2.53.0-Linux
fetch> object-format=sha1
fetch> 0001
fetch> thin-pack
fetch> no-progress
fetch> include-tag
fetch> ofs-delta
fetch> shallow d8cb441e75f1c61b75253727da3423b2b4006a63
fetch> deepen 2147483647
fetch> want 2f135355ec909ba8b47bfc73cc9fdd7b878b5d26
fetch> have 2f135355ec909ba8b47bfc73cc9fdd7b878b5d26
fetch> have b72f264c83790c73fbd39b879bf4f5c490e33e14
fetch> have d8cb441e75f1c61b75253727da3423b2b4006a63

$ git -C tip rev-list --count HEAD
9

$ ls tip/.git/shallow; print "status $?"
ls: cannot access 'tip/.git/shallow': No such file or directory
status 2

$ git -C tip count-objects -v | sed -n "1p;3p;4p"
count: 16
in-pack: 11
packs: 1
```

`--unshallow` is `deepen 2147483647` on the wire: the largest value that fits in a signed 32-bit integer, which is how the protocol spells *all of it*. The client offers the three commits it has as `have` lines, so only the missing six are sent.

Afterwards there are nine commits, `.git/shallow` is gone — the file is removed, not emptied — and the object store holds the original pack of eleven plus sixteen loose objects, the ones that just arrived. A small fetch is exploded into loose objects rather than kept as a pack, which [[packs-and-performance]] covers; the point here is that an unshallowed repository is an ordinary repository again, with no trace of the boundary left in it.

## The channels the pack travels on

```console runnable
$ MANWIDTH=78 git help protocol-capabilities | col -bx | sed -n "/The stream code can be one of/,+4p"
       The stream code can be one of:

           1 - pack data
           2 - progress messages
           3 - fatal error message just before stream aborts

$ GIT_TRACE_PACKET=1 git clone -q --depth=2 "file://$PWD/srv.git" two 2>&1 | sed "s/.*packet: *//" | grep "^sideband"
sideband< PACK ...
sideband< 0000

$ GIT_TRACE_PACKET=1 git clone --progress --depth=2 "file://$PWD/srv.git" three 2>&1 | sed "s/.*packet: *//" | grep "Total 13"
sideband< \2Total 13 (delta 1), reused 0 (delta 0), pack-reused 0 (from 0)
remote: Total 13 (delta 1), reused 0 (delta 0), pack-reused 0 (from 0)

$ git init -q -b main visible

$ git -C visible fetch --progress ../srv.git main 2>&1 | head -4
remote: Enumerating objects: 27, done.
remote: Counting objects: 100% (27/27), done.
remote: Compressing objects: 100% (18/18), done.
remote: Total 27 (delta 7), reused 0 (delta 0), pack-reused 0 (from 0)
```

The pack does not arrive on its own stream. With `side-band-64k` in force, every packet carries a one-byte channel code, and Git's own documentation lists the three: pack data, progress messages, and a fatal error just before the stream aborts.

The trace labels those packets `sideband`. A quiet clone shows two of them: `PACK ...`, which is how the trace abbreviates the pack payload it will not print, and the `0000` that ends the stream. Ask for progress and channel 2 appears — the trace prints `\2` and the message, and the very same text turns up a line later as `remote: Total 13 …`, because channel 2 is exactly where the `remote:` lines in every fetch and push come from.

The last command is that view from the user's side: `Enumerating`, `Counting`, `Compressing`, `Total`, each one a channel 2 packet written by `upload-pack` on the other side of the pipe. When a transfer hangs, the last `remote:` line tells you which phase the server was in — and now you know why that information arrives at all.

## Practice

```task
id: fsp-filter-the-blobs
title: Fetch the history without the files
goal: |
  `~/lab/protocols-and-negotiation/thin` holds the bare repository `srv.git`, which allows filtering, and a full clone named `full`.

  Create an empty repository `lean` and fetch `main` into it with the commits and trees but none of the file contents. Then read one of the missing blobs and see what happens. Write four files in the lab directory:

  - `objects.txt`: the `in-pack:` line of `git count-objects -v` in `lean` after the fetch;
  - `promisor.txt`: the value of the `promisor` setting the fetch wrote for that remote;
  - `filter.txt`: the value of the `partialclonefilter` setting it wrote;
  - `after.txt`: the `in-pack:` line after you read the blob of `entry1.md` in `lean`.
hints:
  - 'The filter is `--filter=blob:none`, and it goes on the `git fetch` command line.'
  - 'The remote section is named after the path you fetched from: `git -C lean config get remote.../srv.git.promisor` is awkward, so read `lean/.git/config` or use `git -C lean config get --regexp promisor`.'
  - '`git -C full rev-parse HEAD:entry1.md` gives you the blob name to ask for, and `git cat-file -s` asks for it.'
checks:
  - name: The blobs stayed behind
    run: "cd /home/learner/lab/protocols-and-negotiation/thin && cat objects.txt"
    expect: "in-pack: 18"
  - name: The remote is a promisor
    run: "cd /home/learner/lab/protocols-and-negotiation/thin && cat promisor.txt"
    expect: "true"
  - name: And the filter was recorded
    run: "cd /home/learner/lab/protocols-and-negotiation/thin && cat filter.txt"
    expect: "blob:none"
  - name: Reading one backfilled one
    run: "cd /home/learner/lab/protocols-and-negotiation/thin && cat after.txt"
    expect: "in-pack: 19"
setup: |
  FILTER_DIR=/home/learner/lab/protocols-and-negotiation/thin
  @include shared/filter-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/thin
  rm -rf lean
  git init -q -b main lean
  git -C lean fetch -q --filter=blob:none ../srv.git main
  git -C lean count-objects -v | grep "^in-pack:" > objects.txt
  git -C lean config get --regexp promisor | cut -d" " -f2 > promisor.txt
  git -C lean config get --regexp partialclonefilter | cut -d" " -f2 > filter.txt
  B=$(git -C full rev-parse HEAD:entry1.md)
  git -C lean cat-file -s "$B" > /dev/null
  git -C lean count-objects -v | grep "^in-pack:" > after.txt
  cat objects.txt promisor.txt filter.txt after.txt
```

```task
id: fsp-filter-by-size
title: Three filters, three packs
goal: |
  `~/lab/protocols-and-negotiation/sized` holds the same repository and clone. `ledger.md` is 491 bytes; the eight `entry*.md` files are 8 bytes each.

  Fetch `main` into three new empty repositories, one per filter — `blob:limit=256`, `tree:0` and no filter at all — and measure each. Then capture the request line that carries a filter. Write four files in the lab directory:

  - `limit.txt`: the `in-pack:` line after the `blob:limit=256` fetch;
  - `tree.txt`: the `in-pack:` line after the `tree:0` fetch;
  - `all.txt`: the `count:` line after the unfiltered fetch — a filtered fetch always keeps its pack, while an unfiltered one this small is exploded into loose objects, so the objects are counted on a different line;
  - `line.txt`: the line of a packet trace that carries the size filter, from `filter` to the end.
hints:
  - 'Each fetch needs its own empty repository, or the second measurement is not a measurement.'
  - '`git count-objects -v` prints both lines; `grep "^in-pack:"` picks the pack total and `grep "^count:"` the loose one.'
  - '`GIT_TRACE_PACKET=1 … 2>&1 | sed "s/.*packet: *//"` leaves the protocol lines, and `grep -o "filter .*"` keeps the one.'
checks:
  - name: Only the big blob was cut
    run: "cd /home/learner/lab/protocols-and-negotiation/sized && cat limit.txt"
    expect: "in-pack: 26"
  - name: Commits alone
    run: "cd /home/learner/lab/protocols-and-negotiation/sized && cat tree.txt"
    expect: "in-pack: 9"
  - name: And everything, for comparison
    run: "cd /home/learner/lab/protocols-and-negotiation/sized && cat all.txt"
    expect: "count: 27"
  - name: The filter on the wire
    run: "cd /home/learner/lab/protocols-and-negotiation/sized && cat line.txt"
    expect: "filter blob:limit=256"
setup: |
  FILTER_DIR=/home/learner/lab/protocols-and-negotiation/sized
  @include shared/filter-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/sized
  rm -rf small commits every
  git init -q -b main small
  git init -q -b main commits
  git init -q -b main every
  GIT_TRACE_PACKET=1 git -C small fetch -q --filter=blob:limit=256 ../srv.git main 2> small-trace.txt
  git -C commits fetch -q --filter=tree:0 ../srv.git main
  git -C every fetch -q ../srv.git main
  git -C small count-objects -v | grep "^in-pack:" > limit.txt
  git -C commits count-objects -v | grep "^in-pack:" > tree.txt
  git -C every count-objects -v | grep "^count:" > all.txt
  sed "s/.*packet: *//" small-trace.txt | grep -o "filter .*" | head -1 > line.txt
  cat limit.txt tree.txt all.txt line.txt
```

```task
id: fsp-go-shallow
title: One commit, then three, then all of them
goal: |
  `~/lab/protocols-and-negotiation/depth` holds the same bare repository with nine commits on `main`.

  Clone it with a depth of one — a filter or a depth needs a `file://` URL, since a clone from a path copies the object store instead — then deepen it by two, then fill it in completely. Write four files in the lab directory:

  - `one.txt`: how many commits are reachable from `HEAD` in the shallow clone;
  - `boundary.txt`: the subject of the commit named in `.git/shallow` after the deepening;
  - `three.txt`: how many commits are reachable after the deepening;
  - `nine.txt`: how many after you fill it in.
hints:
  - '`git clone --depth=1 "file://$PWD/srv.git" tip` makes the shallow clone in the lab directory.'
  - '`git -C tip fetch --deepen=2` asks for two more commits than it has; `--unshallow` asks for the rest.'
  - '`git log --no-walk --format=%s $(cat tip/.git/shallow)` names the boundary commit.'
checks:
  - name: A clone of one commit
    run: "cd /home/learner/lab/protocols-and-negotiation/depth && cat one.txt"
    expect: "1"
  - name: The boundary moved back
    run: "cd /home/learner/lab/protocols-and-negotiation/depth && cat boundary.txt"
    expect: "yard: entry 7"
  - name: Two more commits
    run: "cd /home/learner/lab/protocols-and-negotiation/depth && cat three.txt"
    expect: "3"
  - name: And then all of them
    run: "cd /home/learner/lab/protocols-and-negotiation/depth && cat nine.txt"
    expect: "9"
setup: |
  FILTER_DIR=/home/learner/lab/protocols-and-negotiation/depth
  @include shared/filter-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/depth
  rm -rf tip
  git clone -q --depth=1 "file://$PWD/srv.git" tip
  git -C tip rev-list --count HEAD > one.txt
  git -C tip fetch -q --deepen=2
  git -C tip log --no-walk --format=%s $(cat tip/.git/shallow) > boundary.txt
  git -C tip rev-list --count HEAD > three.txt
  git -C tip fetch -q --unshallow
  git -C tip rev-list --count HEAD > nine.txt
  cat one.txt boundary.txt three.txt nine.txt
```

```task
id: fsp-read-the-channels
title: Read a shallow clone off the wire
goal: |
  `~/lab/protocols-and-negotiation/channels` holds the same bare repository.

  Make a depth-one clone with `GIT_TRACE_PACKET=1` and keep the trace, then pull four lines out of it. Write four files in the lab directory, each holding one trace line with the `packet:` prefix and timestamp stripped:

  - `deepen.txt`: the line in which the client asks for a depth;
  - `shallow.txt`: the line in which the server names the boundary commit;
  - `pack.txt`: the side-band line that carries the pack;
  - `end.txt`: the side-band line that ends the stream.
hints:
  - '`sed "s/.*packet: *//"` removes the timestamp and the source file, leaving lines like `clone> deepen 1`.'
  - 'The trace labels the client of a clone `clone` and the multiplexed stream `sideband`.'
  - 'The pack payload is not printed; the trace writes it as three dots.'
checks:
  - name: The client asked for one commit
    run: "cd /home/learner/lab/protocols-and-negotiation/channels && cat deepen.txt"
    expect: "clone> deepen 1"
  - name: The server named the boundary
    run: "cd /home/learner/lab/protocols-and-negotiation/channels && cat shallow.txt"
    expect: "clone< shallow 2f135355ec909ba8b47bfc73cc9fdd7b878b5d26"
  - name: The pack came through the side-band
    run: "cd /home/learner/lab/protocols-and-negotiation/channels && cat pack.txt"
    expect: "sideband< PACK ..."
  - name: And the stream was flushed
    run: "cd /home/learner/lab/protocols-and-negotiation/channels && cat end.txt"
    expect: "sideband< 0000"
setup: |
  FILTER_DIR=/home/learner/lab/protocols-and-negotiation/channels
  @include shared/filter-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/channels
  rm -rf tip
  GIT_TRACE_PACKET=1 git clone -q --depth=1 "file://$PWD/srv.git" tip 2> trace.txt
  sed "s/.*packet: *//" trace.txt > packets.txt
  grep "deepen" packets.txt | head -1 > deepen.txt
  grep "< shallow " packets.txt | head -1 > shallow.txt
  grep "PACK" packets.txt | head -1 > pack.txt
  grep "^sideband< 0000" packets.txt | head -1 > end.txt
  cat deepen.txt shallow.txt pack.txt end.txt
```

```quiz
id: fsp-filter-warnings
question: "You run `git clone --filter=blob:none /srv/yard.git` and the clone has every blob in it. What happened?"
options:
  - id: a
    text: "A clone from a path copies the object store instead of speaking the protocol, so the filter was ignored with a warning — `file://` would have used the protocol"
    correct: true
  - id: b
    text: "The filter only applies to fetches, never to clones"
  - id: c
    text: "The blobs were backfilled during the checkout, so the filter did work"
  - id: d
    text: "`blob:none` excludes only blobs larger than the pack window, and these were small"
explanation: |
  There are two ways to get a full repository from a filtered command, and both only warn: a local clone, which copies or hardlinks the objects, and a server with `uploadpack.allowFilter` turned off, which says `filtering not recognized by server, ignoring`. Since both exit 0, measure the object count rather than trusting the command line. A checkout does backfill blobs, which is a third reason to measure with `--no-checkout` or a bare fetch.
```

```quiz
id: fsp-promisor-config
question: "A filtered fetch wrote `promisor = true` and `partialclonefilter = blob:none` under the remote. What do those two settings do?"
options:
  - id: a
    text: "They record that objects may be missing and that this remote will supply them on demand, which is what makes a later `cat-file` fetch one object instead of failing"
    correct: true
  - id: b
    text: "They are a note for the next fetch, so that it reuses the same filter; missing objects are an error either way"
  - id: c
    text: "They mark the repository as read-only until `git fetch --refetch` completes it"
  - id: d
    text: "They tell `git gc` not to prune the objects that were left out"
explanation: |
  Without a promisor remote a missing object is corruption. With one it is a promise, and Git resolves it by fetching exactly what was asked for — the object count goes up by one, in a pack of its own. The repository format version is bumped to 1 at the same time, because an older Git must not read a repository whose objects may legitimately be absent.
```

```quiz
id: fsp-shallow-info
question: "A deepening fetch came back with `shallow d8cb441…` and `unshallow 2f13535…` in its `shallow-info` section. What is the client being told?"
options:
  - id: a
    text: "`d8cb441` is the new boundary, and `2f13535` is no longer one — it now has its parents, so remove it from `.git/shallow`"
    correct: true
  - id: b
    text: "`d8cb441` was grafted onto `2f13535`, which has been rewritten"
  - id: c
    text: "`2f13535` could not be deepened and was skipped; `d8cb441` was sent instead"
  - id: d
    text: "Both commits are boundaries now, one per branch"
explanation: |
  `.git/shallow` is a list of commits whose parents Git pretends do not exist. A deepening changes that list in both directions: new commits become boundaries and old boundaries stop being boundaries, so the server sends both kinds of line and the client rewrites the file. `--unshallow` ends with the file removed altogether.
```

```quiz
id: fsp-sideband-channels
question: "In a packet trace, what are the lines labelled `sideband`?"
options:
  - id: a
    text: "The multiplexed stream: channel 1 carries the pack, channel 2 the progress messages you see as `remote:`, channel 3 a fatal error"
    correct: true
  - id: b
    text: "The second TCP connection Git opens for the pack, so that progress is not blocked"
  - id: c
    text: "Packets the trace could not parse, printed raw"
  - id: d
    text: "Keep-alive packets sent while the server counts objects"
explanation: |
  With `side-band-64k` every packet in the pack-transfer phase starts with a channel byte, which is how one pipe carries both the pack and the commentary. That is where the `remote:` lines come from, and why the last one before a hang tells you which phase the server was in.
```
