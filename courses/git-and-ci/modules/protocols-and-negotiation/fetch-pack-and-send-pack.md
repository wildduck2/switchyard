---
id: fetch-pack-and-send-pack
title: "Fetch-pack and send-pack"
summary: "`git fetch` and `git push` are wrappers. Underneath, `git fetch-pack` and `git send-pack` run on the client and talk to a `git upload-pack` or `git receive-pack` process on the server. This lesson moves branches between isolated local repositories with the plumbing alone, reads both servers' opening advertisements, watches the server process get spawned, and reads a push on the wire."
minutes: 105
objectives:
  - "Read the opening advertisement of `git upload-pack --advertise-refs` and `git receive-pack --advertise-refs` and explain why they differ"
  - "Transfer objects into an empty repository with `git fetch-pack` and create the ref yourself"
  - "Use `git fetch-pack --all` and `-k` and tell loose objects from a kept pack"
  - "Send a branch with `git send-pack`, including the dry run, and show which refs it does not update"
  - "Reproduce a non-fast-forward rejection, a failed `--atomic` push, a forced update and a deletion"
  - "Point `--upload-pack` and `--receive-pack` at a wrapper to see how the server process is invoked"
  - "Read the update command and the `report-status` reply of a push in a packet trace"
sources:
  - title: "git-fetch-pack(1)"
    url: https://git-scm.com/docs/git-fetch-pack
  - title: "git-send-pack(1)"
    url: https://git-scm.com/docs/git-send-pack
  - title: "git-upload-pack(1)"
    url: https://git-scm.com/docs/git-upload-pack
  - title: "git-receive-pack(1)"
    url: https://git-scm.com/docs/git-receive-pack
resources:
  - title: "gitprotocol-pack(5)"
    url: https://git-scm.com/docs/gitprotocol-pack
    kind: reference
    note: "The exchange these four commands implement, written out as a grammar."
  - title: "git-update-ref(1)"
    url: https://git-scm.com/docs/git-update-ref
    kind: reference
    note: "What fetch-pack leaves for you to do."
---

## Two servers, one directory

```console runnable
$ ls
bin
hooks
srv.git
work

$ git -C srv.git show-ref
19f0686fc69461d8bdeaafe08657abfa75fbab7e refs/heads/main
b04b4d2dc39bd80fa7b5fb3d2d7a03f84faa9af3 refs/heads/topic
adae14f89d265a2efcced086ab36bf4a5826ab65 refs/tags/v1

$ git -C work log --oneline --all --decorate | head -5
58ec1aa (back) yard: rewound
825aab6 (newbr) yard: a new branch
953ca16 (HEAD -> main) yard: entry 4
b04b4d2 (origin/topic) yard: the topic
19f0686 (tag: v1, origin/main, origin/HEAD) yard: entry 3

$ git -C work status --short --branch
## main...origin/main [ahead 1]
```

The lab holds a bare repository `srv.git` with `main`, `topic` and an annotated tag, a clone `work` that is one commit ahead of it, and two directories we will come back to: `bin`, holding a pair of wrapper scripts, and `hooks`, holding a hook to install later.

`work` also has two branches that were made for this lesson: `newbr`, a new branch off the server's `main`, and `back`, which starts one commit *before* the server's `main` and adds its own commit. Those two are the material for the rejections further down.

Everything here is local. There is no network, no daemon and no SSH — and the four commands below still run exactly as they would across one, because the transport is the only part that changes.

## What each server says first

```console runnable
$ git upload-pack --advertise-refs srv.git | cat -v; print
011119f0686fc69461d8bdeaafe08657abfa75fbab7e HEAD^@multi_ack thin-pack side-band side-band-64k ofs-delta shallow deepen-since deepen-not deepen-relative no-progress include-tag multi_ack_detailed no-done symref=HEAD:refs/heads/main object-format=sha1 agent=git/2.53.0-Linux
003d19f0686fc69461d8bdeaafe08657abfa75fbab7e refs/heads/main
003eb04b4d2dc39bd80fa7b5fb3d2d7a03f84faa9af3 refs/heads/topic
003aadae14f89d265a2efcced086ab36bf4a5826ab65 refs/tags/v1
003d19f0686fc69461d8bdeaafe08657abfa75fbab7e refs/tags/v1^{}
0000

$ git upload-pack --advertise-refs srv.git | tr "\0" "\n" | sed -n 2p | wc -w
16

$ git receive-pack --advertise-refs srv.git | cat -v; print
00b719f0686fc69461d8bdeaafe08657abfa75fbab7e refs/heads/main^@report-status report-status-v2 delete-refs side-band-64k quiet atomic ofs-delta object-format=sha1 agent=git/2.53.0-Linux
003eb04b4d2dc39bd80fa7b5fb3d2d7a03f84faa9af3 refs/heads/topic
003aadae14f89d265a2efcced086ab36bf4a5826ab65 refs/tags/v1
0000

$ git receive-pack --advertise-refs srv.git | tr "\0" "\n" | sed -n 2p | wc -w
9
```

Both server programs can be asked to print their opening advertisement and exit, and the two are not the same shape.

`git upload-pack --advertise-refs` — the fetch side — leads with `HEAD`, carries sixteen capabilities after the NUL, and ends with `refs/tags/v1^{}`: the *peeled* tag, the commit the annotated tag points at. A client that wants to fetch a tag needs to know what is under it.

`git receive-pack --advertise-refs` — the push side — has no `HEAD` line, no peeled tag, and nine capabilities. Of those nine, four exist only here: `report-status`, `report-status-v2`, `delete-refs` and `atomic`. A push needs to be told what happened to each ref, to be allowed to delete one, and to ask for all-or-nothing. A fetch needs none of that, and its `shallow`, `deepen-*`, `include-tag` and `multi_ack*` capabilities are meaningless to a push.

The two lists are the clearest statement of the asymmetry: fetching is a negotiation about history, pushing is a transaction about refs. The byte framing — the four hex digits, the NUL, the `0000` — is the pkt-line format from [[hosting-and-transports]] and the lessons before this one.

## fetch-pack moves objects, not refs

```console runnable
$ git init -q -b main fresh

$ git -C fresh fetch-pack ../srv.git refs/heads/main
remote: Enumerating objects: 9, done.
remote: Counting objects: 100% (9/9), done.
remote: Compressing objects: 100% (3/3), done.
remote: Total 9 (delta 0), reused 0 (delta 0), pack-reused 0 (from 0)
19f0686fc69461d8bdeaafe08657abfa75fbab7e refs/heads/main

$ git -C fresh show-ref; print "status $?"
status 1

$ git -C fresh count-objects -v | sed -n "1p;3p"
count: 9
in-pack: 0

$ git -C fresh log --oneline main
fatal: ambiguous argument 'main': unknown revision or path not in the working tree.
Use '--' to separate paths from revisions, like this:
'git <command> [<revision>...] -- [<file>...]'

$ O=$(git -C fresh fetch-pack ../srv.git refs/heads/main 2>/dev/null | cut -d" " -f1); print "$O"
19f0686fc69461d8bdeaafe08657abfa75fbab7e

$ git -C fresh update-ref refs/heads/main "$O"

$ git -C fresh log --oneline
19f0686 yard: entry 3
e8b9ceb yard: entry 2
ae29aec yard: entry 1
```

`git init`, then one plumbing command, and the empty repository has three commits of history in it. Read what `fetch-pack` printed: one line, the object name and the ref it came from. The `remote:` lines above it come from the other process — `upload-pack`, started for this one transfer, counting and compressing on the other side of a pipe.

Then look at what the repository has. Nine loose objects, and `git show-ref` prints *nothing* and exits 1. There is no `main`. `git log main` fails with the usual ambiguous-argument message, because nothing in this repository names that commit.

That is the whole difference between the plumbing and the porcelain. `fetch-pack` moves objects and reports what it found; deciding which local ref should point at the result is `git fetch`'s job, through the refspec. Here we do it ourselves: run `fetch-pack` again — it transfers nothing the second time, since the objects are already present, and still prints the line — keep the object name, and hand it to `git update-ref`. Now `git log` works.

## Everything, and keeping the pack

```console runnable
$ git init -q -b main every

$ git -C every fetch-pack --all ../srv.git 2>/dev/null
19f0686fc69461d8bdeaafe08657abfa75fbab7e HEAD
19f0686fc69461d8bdeaafe08657abfa75fbab7e refs/heads/main
b04b4d2dc39bd80fa7b5fb3d2d7a03f84faa9af3 refs/heads/topic
adae14f89d265a2efcced086ab36bf4a5826ab65 refs/tags/v1

$ git -C every count-objects -v | sed -n "1p;3p"
count: 13
in-pack: 0

$ git init -q -b main kept

$ git -C kept fetch-pack -k --all ../srv.git 2>/dev/null
keep	4f73480ad26bb34d7a619ed564657d50266b3fef
19f0686fc69461d8bdeaafe08657abfa75fbab7e HEAD
19f0686fc69461d8bdeaafe08657abfa75fbab7e refs/heads/main
b04b4d2dc39bd80fa7b5fb3d2d7a03f84faa9af3 refs/heads/topic
adae14f89d265a2efcced086ab36bf4a5826ab65 refs/tags/v1

$ git -C kept count-objects -v | sed -n "1p;3p;4p"
count: 0
in-pack: 13
packs: 1

$ ls kept/.git/objects/pack
pack-4f73480ad26bb34d7a619ed564657d50266b3fef.idx
pack-4f73480ad26bb34d7a619ed564657d50266b3fef.keep
pack-4f73480ad26bb34d7a619ed564657d50266b3fef.pack
pack-4f73480ad26bb34d7a619ed564657d50266b3fef.rev

$ git -C every fetch-pack ../srv.git main; print "status $?"
error: no such remote ref main
status 1
```

`--all` asks for every advertised ref and prints four lines, `HEAD` among them: thirteen objects, four more than `main` alone, because `topic` and the tag object come too. Note where `--all` goes — before the repository, since anything after it is read as a ref to fetch.

`-k` changes what happens when the pack lands. Without it a small pack is exploded into loose objects, which is why the counts above read `count: 13` and `in-pack: 0`. With it the pack is kept whole and indexed: `count: 0`, `in-pack: 13`, `packs: 1`, and four files in `.git/objects/pack` — the pack, its index, its reverse index and a `.keep` file that tells `git gc` to leave it alone. The hexadecimal name is that pack's own checksum, so it will read differently in your copy. [[packs-and-performance]] is where that file set is taken apart.

The last command is the one that catches everybody. `fetch-pack` takes ref names as the server advertises them, not the shorthands the porcelain accepts: `main` is not a ref, `refs/heads/main` is, and asking for the first gets you `error: no such remote ref main` and status 1.

## send-pack, dry and wet

```console runnable
$ git clone -q --bare srv.git srv2.git

$ git -C work send-pack -n ../srv2.git main
To ../srv2.git
   19f0686..953ca16  main -> main

$ git -C srv2.git log --oneline -1 main
19f0686 yard: entry 3

$ git -C work send-pack ../srv2.git main
To ../srv2.git
   19f0686..953ca16  main -> main

$ git -C srv2.git log --oneline -1 main
953ca16 yard: entry 4

$ git -C work log --oneline -1 origin/main
19f0686 yard: entry 3

$ git -C work send-pack ../srv2.git main
Everything up-to-date

$ git -C work send-pack --helper-status ../srv2.git main
ok refs/heads/main up to date
error refs/heads/topic no match
error refs/tags/v1 no match
Everything up-to-date
```

The push side starts with a clone of the server so the rest of the lesson has something to break. `send-pack -n` is the dry run: it holds the whole conversation, prints the update it would make — the old and new object names, and `main -> main` — and the server's `main` is still at `yard: entry 3` afterwards.

Run it for real and the server moves to `yard: entry 4`. Now read the next line carefully: in `work`, `origin/main` is *still* `yard: entry 3`. `send-pack` updated the ref on the server and did not touch the remote-tracking ref at home — that bookkeeping belongs to `git push`, exactly as ref creation belonged to `git fetch` above.

A second send has nothing to do and says `Everything up-to-date`. `--helper-status` is the machine-readable version of the same report, and it answers for every ref the server advertised: `ok refs/heads/main up to date`, and `error … no match` for `topic` and the tag, meaning no refspec on the command line mentioned them. That is the format a remote helper would hand back to the transport layer.

## What the server refuses

```console runnable
$ git -C work log --oneline -1 back
58ec1aa yard: rewound

$ git -C work send-pack ../srv2.git back:refs/heads/main; print "status $?"
To ../srv2.git
 ! [rejected]        back -> main (non-fast-forward)
status 1

$ git -C work send-pack --atomic ../srv2.git newbr:refs/heads/newbr back:refs/heads/main; print "status $?"
error: atomic push failed for ref refs/heads/main. status: 2
To ../srv2.git
 ! [rejected]        back -> main (non-fast-forward)
 ! [rejected]        newbr -> newbr (atomic push failed)
status 1

$ git -C srv2.git show-ref | wc -l
3

$ git -C work send-pack ../srv2.git newbr:refs/heads/newbr back:refs/heads/main; print "status $?"
To ../srv2.git
 * [new branch]      newbr -> newbr
 ! [rejected]        back -> main (non-fast-forward)
status 1

$ git -C srv2.git show-ref | wc -l
4

$ git -C work send-pack ../srv2.git +back:refs/heads/main
To ../srv2.git
 + 953ca16...58ec1aa back -> main (forced update)

$ git -C work send-pack ../srv2.git :refs/heads/newbr
To ../srv2.git
 - [deleted]         newbr
```

`back` is the branch that starts behind the server's `main`, so sending it is not a fast-forward, and the refusal comes back as the familiar line with `(non-fast-forward)` and status 1. The refusal is the server's: `receive-pack` compared the old value it advertised with what the client asked for.

`--atomic` is the interesting one. Asked to create `newbr` *and* rewind `main`, the server rejects both — the error names the ref that actually failed, and the second line gives `(atomic push failed)` as the reason for the innocent one. Counting refs on the server afterwards gives three: `newbr` was never created. Drop `--atomic` and the same pair of refspecs gets you a partial push — `newbr` is created, `main` is still rejected, status is still 1, and the server now has four refs. Those two outcomes, from one command and one flag, are worth remembering before scripting a multi-ref push.

The last two refspec forms are the ones that do move a ref the server would otherwise defend. A leading `+` forces the update, and the report shows `+`, three dots instead of two, and `(forced update)`. A refspec with an empty left side deletes the ref — that is what `delete-refs` in the advertisement was promising. Both are plumbing: no hook, no reflog on this side, no confirmation. [[hooks-and-policy]] is where a server stops accepting either.

## Watching the server process

```console runnable
$ cat bin/log-upload-pack
#!/bin/sh
printf 'upload-pack %s\n' "$*" >> "$(dirname "$0")/../calls.log"
exec git upload-pack "$@"

$ cat hooks/post-receive
#!/bin/sh
while read -r old new ref; do
  printf 'post-receive saw %s\n' "$ref"
done

$ git clone -q --bare srv.git srv3.git

$ git -C work fetch-pack --upload-pack=$PWD/bin/log-upload-pack ../srv3.git refs/heads/topic 2>/dev/null
b04b4d2dc39bd80fa7b5fb3d2d7a03f84faa9af3 refs/heads/topic

$ git -C work send-pack --receive-pack=$PWD/bin/log-receive-pack ../srv3.git main
To ../srv3.git
   19f0686..953ca16  main -> main

$ cat calls.log
upload-pack ../srv3.git
receive-pack ../srv3.git

$ cp hooks/post-receive srv3.git/hooks/post-receive && chmod +x srv3.git/hooks/post-receive

$ git -C work send-pack ../srv3.git newbr:refs/heads/newbr
remote: post-receive saw refs/heads/newbr
To ../srv3.git
 * [new branch]      newbr -> newbr
```

Here is the proof that there are two processes. `bin/log-upload-pack` is a three-line shell script that appends its arguments to a log and then execs the real `git upload-pack`; its sibling does the same for `receive-pack`. `--upload-pack` and `--receive-pack` tell the client to run those instead.

The log has one line per transfer, and each shows the one argument the client passes: the repository path. That is the whole interface. The client hands the server program a directory, and everything after that happens in pkt-lines over the pair's stdin and stdout — which is why the same two programs serve a local path, an SSH command and a CGI request without knowing which they are in.

Then the hook. Copy `hooks/post-receive` into the server's own hooks directory, make it executable, and push a branch: the hook's output comes back prefixed `remote:`, through the side-band, because `receive-pack` ran it with the ref that changed on its standard input. A fetch has no equivalent — nothing on the server changes — which is why the log above shows `upload-pack` being invoked but no hook firing.

## The push on the wire

```console runnable
$ GIT_TRACE_PACKET=1 git -C work send-pack ../srv3.git back:refs/heads/traced 2>&1 | sed "s/.*packet: *//" | grep "^git" > wire.txt

$ grep "^git> " wire.txt
git> 0000000000000000000000000000000000000000 58ec1aaab019065ebc865d327cd3c0857a8f9d0e refs/heads/traced\0 report-status-v2 side-band-64k quiet object-format=sha1 agent=git/2.53.0-Linux
git> 0000

$ grep "^git< " wire.txt | tail -4
git< 0000
git< unpack ok
git< ok refs/heads/traced
git< 0000

$ grep -c "^git" wire.txt
10
```

One traced push, filtered to the client's own packets, is ten lines. Five are the advertisement it read — four refs and the flush — and three are the report it was sent. The two it wrote are the whole request.

The first is the update command: the old object name (all zeros, because `refs/heads/traced` does not exist yet), the new one, the ref, then a NUL and the capabilities the client is choosing to use — `report-status-v2`, `side-band-64k`, `quiet`, `object-format=sha1` and its agent string, a subset of the nine the server offered. After the flush comes the packfile itself, which the trace does not print.

The reply is two pkt-lines inside the side-band: `unpack ok`, meaning the pack was indexed, then one line per ref — `ok refs/heads/traced`. A rejection takes the same shape with `ng` and a reason instead, which is what the `! [rejected]` lines earlier in this lesson were made from.

## Practice

```task
id: fp-fetch-by-hand
title: Fetch objects, then make the ref
goal: |
  `~/lab/protocols-and-negotiation/plumb` holds the bare repository `srv.git` and a clone `work`.

  Create an empty repository `fresh` in the lab directory and use `git fetch-pack` — not `git fetch` — to bring in the server's `topic` branch. Then show what the repository does and does not have, and finish the job by hand. Write four files in the lab directory:

  - `norefs.txt`: the exit status of `git show-ref` in `fresh` straight after the transfer;
  - `count.txt`: the `count:` line of `git count-objects -v` in `fresh`;
  - `subject.txt`: the subject of the commit at `refs/heads/topic` in `fresh`, after you create that ref;
  - `commits.txt`: how many commits are reachable from it.
hints:
  - '`fetch-pack` wants the ref exactly as the server advertises it, so `refs/heads/topic` rather than `topic`.'
  - 'It prints the object name it fetched on standard output; `cut -d" " -f1` keeps it.'
  - '`git update-ref refs/heads/topic <oid>` is the step `git fetch` would have done for you.'
checks:
  - name: No refs were created
    run: "cd /home/learner/lab/protocols-and-negotiation/plumb && cat norefs.txt"
    expect: "1"
  - name: The objects did arrive
    run: "cd /home/learner/lab/protocols-and-negotiation/plumb && cat count.txt"
    expect: "count: 12"
  - name: The ref you made
    run: "cd /home/learner/lab/protocols-and-negotiation/plumb && cat subject.txt"
    expect: "yard: the topic"
  - name: With its history behind it
    run: "cd /home/learner/lab/protocols-and-negotiation/plumb && cat commits.txt"
    expect: "4"
setup: |
  PLUMB_DIR=/home/learner/lab/protocols-and-negotiation/plumb
  @include shared/plumb-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/plumb
  rm -rf fresh
  git init -q -b main fresh
  O=$(git -C fresh fetch-pack ../srv.git refs/heads/topic 2>/dev/null | cut -d" " -f1)
  git -C fresh show-ref > /dev/null 2>&1
  echo $? > norefs.txt
  git -C fresh count-objects -v | grep "^count:" > count.txt
  git -C fresh update-ref refs/heads/topic "$O"
  git -C fresh log --format=%s -1 refs/heads/topic > subject.txt
  git -C fresh rev-list --count refs/heads/topic > commits.txt
  cat norefs.txt count.txt subject.txt commits.txt
```

```task
id: fp-keep-the-pack
title: Take everything and keep the pack
goal: |
  `~/lab/protocols-and-negotiation/hand` holds the same bare repository and clone.

  Create an empty repository `kept` and use one `git fetch-pack` run to take every ref the server advertises, keeping the pack instead of exploding it into loose objects. Write four files in the lab directory:

  - `refs.txt`: how many of the lines `fetch-pack` printed name a ref;
  - `loose.txt`: the `count:` line of `git count-objects -v` in `kept`;
  - `inpack.txt`: the `in-pack:` line;
  - `exts.txt`: the extensions of the files in `kept/.git/objects/pack`, sorted, separated by single spaces.
hints:
  - '`--all` has to come before the repository argument, or it is read as the name of a ref to fetch.'
  - 'With `-k` the output has one extra line that names the kept pack, not a ref — count the lines that mention `refs/` or `HEAD`.'
  - '`sed "s/.*\.//" | sort | paste -sd" "` turns a file listing into a line of extensions.'
checks:
  - name: Four refs reported
    run: "cd /home/learner/lab/protocols-and-negotiation/hand && cat refs.txt"
    expect: "4"
  - name: Nothing loose
    run: "cd /home/learner/lab/protocols-and-negotiation/hand && cat loose.txt"
    expect: "count: 0"
  - name: Everything packed
    run: "cd /home/learner/lab/protocols-and-negotiation/hand && cat inpack.txt"
    expect: "in-pack: 13"
  - name: And the pack was kept
    run: "cd /home/learner/lab/protocols-and-negotiation/hand && cat exts.txt"
    expect: "idx keep pack rev"
setup: |
  PLUMB_DIR=/home/learner/lab/protocols-and-negotiation/hand
  @include shared/plumb-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/hand
  rm -rf kept
  git init -q -b main kept
  git -C kept fetch-pack -k --all ../srv.git 2>/dev/null > out.txt
  grep -c "refs/\|HEAD" out.txt > refs.txt
  git -C kept count-objects -v | grep "^count:" > loose.txt
  git -C kept count-objects -v | grep "^in-pack:" > inpack.txt
  ls kept/.git/objects/pack | sed "s/.*\.//" | sort | paste -sd" " > exts.txt
  cat refs.txt loose.txt inpack.txt exts.txt
```

```task
id: fp-send-and-be-refused
title: Send a branch, then be refused
goal: |
  `~/lab/protocols-and-negotiation/push` holds the bare repository `srv.git` and the clone `work`, which is one commit ahead on `main` and also has the branches `newbr` and `back`.

  Make your own bare server `srv2.git` by cloning `srv.git`, then use `git send-pack` — not `git push` — against it: first a dry run, then the real thing, then an `--atomic` push of `newbr` and `back:refs/heads/main` together. Write four files in the lab directory:

  - `dry.txt`: the subject of `srv2.git`'s `main` after the dry run;
  - `sent.txt`: its subject after the real send;
  - `tracking.txt`: the subject of `origin/main` inside `work` after that send;
  - `atomic.txt`: how many refs `srv2.git` has after the atomic push is refused.
hints:
  - '`git clone --bare srv.git srv2.git` gives you a server of your own to push into.'
  - 'The dry-run flag is `-n`, and `send-pack` takes the repository path and then refspecs.'
  - '`back` starts behind the server''s `main`, so that half of the atomic push cannot be a fast-forward — and with `--atomic` neither half lands.'
checks:
  - name: The dry run changed nothing
    run: "cd /home/learner/lab/protocols-and-negotiation/push && cat dry.txt"
    expect: "yard: entry 3"
  - name: The real send moved main
    run: "cd /home/learner/lab/protocols-and-negotiation/push && cat sent.txt"
    expect: "yard: entry 4"
  - name: The tracking ref stayed behind
    run: "cd /home/learner/lab/protocols-and-negotiation/push && cat tracking.txt"
    expect: "yard: entry 3"
  - name: Atomic means neither ref
    run: "cd /home/learner/lab/protocols-and-negotiation/push && cat atomic.txt"
    expect: "3"
setup: |
  PLUMB_DIR=/home/learner/lab/protocols-and-negotiation/push
  @include shared/plumb-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/push
  rm -rf srv2.git
  git clone -q --bare srv.git srv2.git
  git -C work send-pack -n ../srv2.git main
  git -C srv2.git log --format=%s -1 main > dry.txt
  git -C work send-pack ../srv2.git main
  git -C srv2.git log --format=%s -1 main > sent.txt
  git -C work log --format=%s -1 origin/main > tracking.txt
  git -C work send-pack --atomic ../srv2.git newbr:refs/heads/newbr back:refs/heads/main
  git -C srv2.git show-ref | wc -l > atomic.txt
  cat dry.txt sent.txt tracking.txt atomic.txt
```

```task
id: fp-watch-the-servers
title: Watch the server processes
goal: |
  `~/lab/protocols-and-negotiation/watch` holds the bare repository, the clone `work`, the wrapper scripts in `bin` and a hook in `hooks`.

  Count the capabilities each server program advertises, then make a bare `srv3.git` of your own, fetch and send through the wrappers, and install the `post-receive` hook before sending `newbr`. Write four files in the lab directory:

  - `upcaps.txt`: how many capabilities `git upload-pack --advertise-refs srv.git` offers;
  - `rpcaps.txt`: how many `git receive-pack --advertise-refs srv.git` offers;
  - `calls.txt`: the first word of each line of the wrappers' log, in order, separated by a comma;
  - `hooked.txt`: the hook's own message from the output of the push that created `newbr`.
hints:
  - 'The capabilities follow a NUL on the first advertised line: `tr "\0" "\n" | sed -n 2p | wc -w` counts them.'
  - 'The wrappers log to `calls.log` beside them, and `--upload-pack=` and `--receive-pack=` take an absolute path.'
  - 'A hook has to be executable, and its output reaches the client prefixed with `remote:` — `grep -o` can pull out the message alone.'
checks:
  - name: Sixteen on the fetch side
    run: "cd /home/learner/lab/protocols-and-negotiation/watch && cat upcaps.txt"
    expect: "16"
  - name: Nine on the push side
    run: "cd /home/learner/lab/protocols-and-negotiation/watch && cat rpcaps.txt"
    expect: "9"
  - name: One call each
    run: "cd /home/learner/lab/protocols-and-negotiation/watch && cat calls.txt"
    expect: "upload-pack,receive-pack"
  - name: And the hook ran on the server
    run: "cd /home/learner/lab/protocols-and-negotiation/watch && cat hooked.txt"
    expect: "post-receive saw refs/heads/newbr"
setup: |
  PLUMB_DIR=/home/learner/lab/protocols-and-negotiation/watch
  @include shared/plumb-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/watch
  rm -rf srv3.git calls.log
  git upload-pack --advertise-refs srv.git | tr "\0" "\n" | sed -n 2p | wc -w > upcaps.txt
  git receive-pack --advertise-refs srv.git | tr "\0" "\n" | sed -n 2p | wc -w > rpcaps.txt
  git clone -q --bare srv.git srv3.git
  git -C work fetch-pack --upload-pack=$PWD/bin/log-upload-pack ../srv3.git refs/heads/topic 2>/dev/null
  git -C work send-pack --receive-pack=$PWD/bin/log-receive-pack ../srv3.git main
  cut -d" " -f1 calls.log | paste -sd, > calls.txt
  cp hooks/post-receive srv3.git/hooks/post-receive
  chmod +x srv3.git/hooks/post-receive
  git -C work send-pack ../srv3.git newbr:refs/heads/newbr 2>&1 | grep -o "post-receive saw refs/heads/newbr" > hooked.txt
  cat upcaps.txt rpcaps.txt calls.txt hooked.txt
```

```quiz
id: fp-what-fetch-pack-skips
question: "`git fetch-pack ../srv.git refs/heads/main` succeeded, but `git log main` fails. Why?"
options:
  - id: a
    text: "fetch-pack transfers objects and reports what it got; creating a local ref for them is the porcelain's job"
    correct: true
  - id: b
    text: "The objects arrived but are still in a quarantine directory until `git fsck` approves them"
  - id: c
    text: "The transfer only wrote the pack index, so the commits cannot be read until `git gc` runs"
  - id: d
    text: "fetch-pack created `FETCH_HEAD` instead, and `main` needs a second run with `--update-head-ok`"
explanation: |
  The objects are there — `git count-objects -v` shows them, and `git cat-file` reads them. What is missing is a name. `git fetch` would have applied a refspec and written `refs/remotes/origin/main`; the plumbing leaves that to you, which is why one `git update-ref` with the object name fetch-pack printed is enough to finish the job.
```

```quiz
id: fp-advertisement-difference
question: "Why does `receive-pack`'s advertisement carry no `HEAD` line and no peeled tag, while `upload-pack`'s carries both?"
options:
  - id: a
    text: "A push only needs to know the current value of the refs it might update; a fetch needs the default branch and what tags point at"
    correct: true
  - id: b
    text: "`receive-pack` hides `HEAD` so that a client cannot overwrite the default branch"
  - id: c
    text: "Peeled tags are only sent over protocol v2, which `receive-pack` does not speak"
  - id: d
    text: "`HEAD` is omitted because a bare repository has no `HEAD`"
explanation: |
  The advertisement tells the client what it needs for the job at hand. A fetch resolves `HEAD` to pick a default branch and peels tags to know which commits to want. A push compares each ref's advertised value with the old value in its update command, so names and values are all it needs — and the capabilities differ for the same reason.
```

```quiz
id: fp-atomic-outcome
question: "One `send-pack` creates `newbr` and rewinds `main`, and the rewind is not a fast-forward. What do the atomic and non-atomic runs leave on the server?"
options:
  - id: a
    text: "Atomic leaves three refs and rejects both; without it `newbr` is created, `main` is rejected, and the status is still 1"
    correct: true
  - id: b
    text: "Both leave four refs; `--atomic` only changes the wording of the report"
  - id: c
    text: "Atomic retries the rejected ref until it succeeds, so both end up with four refs"
  - id: d
    text: "Without `--atomic` the whole push is refused, because one bad refspec aborts the command before anything is sent"
explanation: |
  Without `--atomic` each ref is decided on its own and a partial push is the normal outcome — the non-zero status is the only sign that something was refused. With it, `receive-pack` puts every update in one transaction, names the ref that genuinely failed, and reports the others as `(atomic push failed)`.
```

```quiz
id: fp-server-invocation
question: "The wrapper log shows one line per transfer, each reading `upload-pack ../srv3.git` or `receive-pack ../srv3.git`. What does that tell you about the server side?"
options:
  - id: a
    text: "The client starts a server process per transfer and passes it the repository path; everything else is pkt-lines over the pipe between them"
    correct: true
  - id: b
    text: "The wrappers are only consulted for local paths, since SSH and HTTP have no server process"
  - id: c
    text: "One long-lived server process handles both transfers, and the log shows it being reconfigured"
  - id: d
    text: "The path argument is the client's working directory, not the repository, which the server locates from the refspec"
explanation: |
  A directory on the command line and a bidirectional pipe is the whole server interface. That is why the same two programs work behind a local path, an SSH command and a CGI request — and why `--upload-pack` and `--receive-pack` exist at all, since a host that keeps `git` somewhere unusual needs the client to name a different program.
```
