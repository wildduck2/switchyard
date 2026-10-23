---
id: protocol-v2
title: "Protocol v2"
summary: "Version 2 of the Git wire protocol replaced one fixed advertisement with a short list of commands the client can call. This lesson runs the same `ls-remote` under versions 0, 1 and 2 against a loopback daemon, reads a v2 conversation packet by packet, watches `ref-prefix` move filtering to the server, and follows the `fetch` command through an incremental fetch and a clone."
minutes: 90
objectives:
  - "Tell versions 0, 1 and 2 apart from the first packet the server sends"
  - "Read a v2 exchange: capability advertisement, command request, delimiter, arguments, response"
  - "Send the v2 handshake by hand and decode the reply packet by packet"
  - "Identify the `ls-refs` arguments and the `symref-target` and `peeled` annotations on ref lines"
  - "Show that `ref-prefix` filters refs on the server instead of in the client"
  - "Follow a `fetch` command through its sections for both an incremental fetch and a clone"
  - "Choose the protocol version with `protocol.version` and with `-c` on one command"
sources:
  - title: "gitprotocol-v2(5)"
    url: https://git-scm.com/docs/gitprotocol-v2
  - title: "gitprotocol-common(5)"
    url: https://git-scm.com/docs/gitprotocol-common
  - title: "git-config(1), protocol.version"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-protocolversion
resources:
  - title: "gitprotocol-pack(5)"
    url: https://git-scm.com/docs/gitprotocol-pack
    kind: reference
    note: "The v0 fetch and push conversations that v2 reorganised."
  - title: "git-ls-remote(1)"
    url: https://git-scm.com/docs/git-ls-remote
    kind: reference
    note: "`--heads` and `--tags` become `ref-prefix` arguments under v2."
---

## Three answers to the same question

```console runnable
$ git config get protocol.version; print "status $?"
status 1

$ GIT_TRACE_PACKET=1 git -c protocol.version=0 ls-remote git://127.0.0.1:9427/yard.git 2>&1 | sed -n 2p | sed "s/.*packet: *//" | cut -c1-56
ls-remote< 5c260928e64fb2429769e1bec302e4da14bd00bc HEAD

$ GIT_TRACE_PACKET=1 git -c protocol.version=1 ls-remote git://127.0.0.1:9427/yard.git 2>&1 | sed -n 2p | sed "s/.*packet: *//" | cut -c1-56
ls-remote< version 1

$ GIT_TRACE_PACKET=1 git -c protocol.version=2 ls-remote git://127.0.0.1:9427/yard.git 2>&1 | sed -n 2p | sed "s/.*packet: *//" | cut -c1-56
ls-remote< version 2
```

`protocol.version` is not set in this repository, and `git config get` says so by printing nothing and exiting 1. The default since Git 2.26 is version 2, which means every command in the previous lesson that asked for version 0 was asking for the old behaviour on purpose.

Run the same `ls-remote` three times and look only at the server's first packet. Under version 0 it is a ref line with the capability list hidden behind a NUL. Under version 1 it is the words `version 1`, followed by exactly the same advertisement — v1 is v0 with a version announcement bolted on, and nothing else. Under version 2 it is `version 2`, and what follows is a different shape entirely.

## The v2 conversation

```console runnable
$ GIT_TRACE_PACKET=1 git -c protocol.version=2 ls-remote git://127.0.0.1:9427/yard.git 2>&1 | sed "s/.*packet: *//" | head -22
ls-remote> git-upload-pack /yard.git\0host=127.0.0.1:9427\0\0version=2\0
ls-remote< version 2
ls-remote< agent=git/2.53.0-Linux
ls-remote< ls-refs=unborn
ls-remote< fetch=shallow wait-for-done
ls-remote< server-option
ls-remote< object-format=sha1
ls-remote< 0000
ls-remote> command=ls-refs
ls-remote> agent=git/2.53.0-Linux
ls-remote> object-format=sha1
ls-remote> 0001
ls-remote> peel
ls-remote> symrefs
ls-remote> unborn
ls-remote> 0000
ls-remote< 5c260928e64fb2429769e1bec302e4da14bd00bc HEAD symref-target:refs/heads/main
ls-remote< 5c260928e64fb2429769e1bec302e4da14bd00bc refs/heads/main
ls-remote< 4569c7862eb04008aec81321bc314b70f767e091 refs/heads/specials
ls-remote< 2157be88276f121bfae9a377629b8a26479f43a3 refs/tags/v1 peeled:8bf9f0d7c0eaa487c11d7ba82648de61f9ec5702
ls-remote< 0000
ls-remote> 0000
```

Read it as four moves.

The client's request carries the version it wants: the same `git-upload-pack` line as before, then an extra NUL, then `version=2`. A v0 server ignores the trailing bytes and answers as always, which is how a v2 client talks to an old server without a round trip to find out.

The server answers with its own capability advertisement — but these are not features bolted onto a ref line. `ls-refs=unborn` and `fetch=shallow wait-for-done` name two *commands* the client may call and the options each accepts; `server-option`, `object-format=sha1` and `agent=` apply to the session. Then a flush, and the server waits. No refs have been sent at all.

The client then calls one command. `command=ls-refs`, the capabilities it is using, a `0001`, and then the arguments: `peel`, `symrefs`, `unborn`. Another flush ends the request.

The server replies with the refs and a flush, and the client sends a final flush to end the session. Four refs here, each on its own packet, and `HEAD` arrives with `symref-target:refs/heads/main` on the end of the line rather than as a capability — v2 moved per-ref information onto the ref.

## The same handshake in bytes

```console runnable
$ printf "git-upload-pack /yard.git\0host=127.0.0.1\0\0version=2\0" | wc -c
52

$ printf "%04x\n" $((52 + 4))
0038

$ { printf "0038"; printf "git-upload-pack /yard.git\0host=127.0.0.1\0\0version=2\0"; printf "0000"; } | nc 127.0.0.1 9427 > v2.bin

$ wc -c < v2.bin
137

$ cut -c1-4 v2.bin
000e
001b
0013
0020
0012
0017
0000

$ cut -c5- v2.bin
version 2
agent=git/2.53.0-Linux
ls-refs=unborn
fetch=shallow wait-for-done
server-option
object-format=sha1
```

The handshake is one packet, as it was in the previous lesson, with eleven more bytes on the end: a NUL, `version=2`, a NUL. Fifty-two bytes of payload, fifty-six with the length, which is `0038`.

The reply is 137 bytes in seven packets, and because every payload ends with a line feed the same `cut` trick reads them. `000e` is 14 — four bytes of length, `version 2` and a line feed. Then the agent, the two commands, `server-option`, `object-format=sha1`, and `0000`. That whole advertisement is smaller than the single first packet of the v0 conversation, and it stays that size no matter how many refs the repository has.

That is the change in one sentence: v0 sends every ref before the client has said what it wants, and v2 sends a menu.

## Commands take arguments

```console runnable
$ GIT_TRACE_PACKET=1 git -c protocol.version=2 ls-remote git://127.0.0.1:9427/yard.git 2>&1 | sed "s/.*packet: *//" | sed -n "/command=ls-refs/,/^ls-remote> 0000/p"
ls-remote> command=ls-refs
ls-remote> agent=git/2.53.0-Linux
ls-remote> object-format=sha1
ls-remote> 0001
ls-remote> peel
ls-remote> symrefs
ls-remote> unborn
ls-remote> 0000

$ GIT_TRACE_PACKET=1 git -c protocol.version=2 ls-remote git://127.0.0.1:9427/yard.git 2>&1 | sed "s/.*packet: *//" | grep "symref-target\|peeled"
ls-remote< 5c260928e64fb2429769e1bec302e4da14bd00bc HEAD symref-target:refs/heads/main
ls-remote< 2157be88276f121bfae9a377629b8a26479f43a3 refs/tags/v1 peeled:8bf9f0d7c0eaa487c11d7ba82648de61f9ec5702
```

The request for `ls-refs` has two parts, separated by the `0001` delimiter packet. Before it: the capabilities this command is using. After it: the arguments. `peel` asks for annotated tags to be resolved, `symrefs` asks for symbolic refs to be reported, `unborn` asks for `HEAD` even when it points at a branch that does not exist yet.

The answers come back annotated. `HEAD` carries `symref-target:refs/heads/main`, and the tag `v1` carries `peeled:` with the commit it resolves to — the pair of facts that v0 delivered as a `symref=` capability and a separate `refs/tags/v1^{}` line.

Three packets are special in this protocol and only these three: `0000` ends a message, `0001` separates a message into parts, and `0002` ends a response. Everything else is data with a length on the front.

## Asking for fewer refs

```console runnable
$ GIT_TRACE_PACKET=1 git -c protocol.version=0 ls-remote --heads git://127.0.0.1:9427/yard.git 2>&1 | grep -c "ls-remote< [0-9a-f]\{40\}"
5

$ GIT_TRACE_PACKET=1 git -c protocol.version=2 ls-remote --heads git://127.0.0.1:9427/yard.git 2>&1 | grep -c "ls-remote< [0-9a-f]\{40\}"
2

$ GIT_TRACE_PACKET=1 git -c protocol.version=2 ls-remote --heads git://127.0.0.1:9427/yard.git 2>&1 | sed "s/.*packet: *//" | grep "ref-prefix"
ls-remote> ref-prefix refs/heads/

$ git -c protocol.version=0 ls-remote --heads git://127.0.0.1:9427/yard.git
5c260928e64fb2429769e1bec302e4da14bd00bc	refs/heads/main
4569c7862eb04008aec81321bc314b70f767e091	refs/heads/specials

$ git -c protocol.version=2 ls-remote --heads git://127.0.0.1:9427/yard.git
5c260928e64fb2429769e1bec302e4da14bd00bc	refs/heads/main
4569c7862eb04008aec81321bc314b70f767e091	refs/heads/specials
```

Here is what the menu buys. `git ls-remote --heads` asks for branches only. Under version 0 the server sends all five refs and the client throws away the three it was not asked about. Under version 2 the client adds `ref-prefix refs/heads/` to its `ls-refs` arguments and the server sends two.

The printed output is identical either way, which is the point: the filtering moved, not the answer. On this repository it saves three lines. On a repository with fifty thousand tags it is the difference between a transfer you notice and one you do not, and it is why `git fetch` of a single branch no longer pays for the whole ref namespace.

## The fetch command

```console runnable
$ git -C work log --oneline | head -2
8bf9f0d yard: entry 1
b1d8417 yard: open the books

$ GIT_TRACE_PACKET=1 git -C work -c protocol.version=2 fetch -q git://127.0.0.1:9427/yard.git main 2>&1 | sed "s/.*packet: *//" | sed -n "/command=fetch/,\$p"
fetch> command=fetch
fetch> agent=git/2.53.0-Linux
fetch> object-format=sha1
fetch> 0001
fetch> thin-pack
fetch> no-progress
fetch> ofs-delta
fetch> want 5c260928e64fb2429769e1bec302e4da14bd00bc
fetch> have 4569c7862eb04008aec81321bc314b70f767e091
fetch> have 8bf9f0d7c0eaa487c11d7ba82648de61f9ec5702
fetch> 0000
fetch< acknowledgments
fetch< ACK 4569c7862eb04008aec81321bc314b70f767e091
fetch< ready
fetch< 0001
fetch< packfile
sideband< PACK ...
sideband< 0000

$ git -C work log --oneline FETCH_HEAD | head -1
5c26092 yard: entry 2
```

The clone in `work` is one commit behind. A fetch calls the second command, and the request has the shape you now expect: `command=fetch`, capabilities, `0001`, then arguments — `thin-pack`, `no-progress`, `ofs-delta`, one `want` for the commit it does not have, and a `have` for each tip it already has.

The response is divided into named sections. `acknowledgments` comes first, carrying an `ACK` for a commit the server also has and the word `ready`, which means the server has enough common history to build the pack. Then `0001`, then the `packfile` section, whose contents arrive multiplexed on the side band — the trace prints `PACK ...` because the pack itself is not text. [[sparse-and-partial]] adds a `filter` argument to this same request, and the sections stay exactly where they are.

Sections are why v2 can grow. A new section can be added to a response and an old client will stop at the one it does not recognise, rather than losing its place in a stream of unlabelled packets.

## A clone has nothing to offer

```console runnable
$ rm -rf fresh; GIT_TRACE_PACKET=1 git -c protocol.version=2 clone -q git://127.0.0.1:9427/yard.git fresh 2>&1 | sed "s/.*packet: *//" > clone.txt

$ sed -n "/command=fetch/,\$p" clone.txt
clone> command=fetch
clone> agent=git/2.53.0-Linux
clone> object-format=sha1
clone> 0001
clone> thin-pack
clone> no-progress
clone> ofs-delta
clone> want 5c260928e64fb2429769e1bec302e4da14bd00bc
clone> want 5c260928e64fb2429769e1bec302e4da14bd00bc
clone> want 4569c7862eb04008aec81321bc314b70f767e091
clone> want 2157be88276f121bfae9a377629b8a26479f43a3
clone> done
clone> 0000
clone< packfile
sideband< PACK ...
sideband< 0000

$ grep -c "0001$" clone.txt
2

$ grep -c "0000$" clone.txt
5
```

The same command looks different when the client is empty. A clone sends four `want` lines and no `have` at all, finishes the arguments with `done`, and the server skips the `acknowledgments` section entirely — there is nothing to negotiate — and answers with `packfile`.

Counting the special packets in the whole clone trace: two `0001` delimiters, one in each command request, and five flushes marking the ends of the advertisement, the two requests, the response and the session.

## Choosing the version

```console runnable
$ git -C work config set --local protocol.version 0

$ GIT_TRACE_PACKET=1 git -C work ls-remote git://127.0.0.1:9427/yard.git 2>&1 | sed -n 2p | sed "s/.*packet: *//" | cut -c1-56
ls-remote< 5c260928e64fb2429769e1bec302e4da14bd00bc HEAD

$ GIT_TRACE_PACKET=1 git -C work -c protocol.version=2 ls-remote git://127.0.0.1:9427/yard.git 2>&1 | sed -n 2p | sed "s/.*packet: *//"
ls-remote< version 2

$ git -C work config unset --local protocol.version

$ GIT_TRACE_PACKET=1 git -C work ls-remote git://127.0.0.1:9427/yard.git 2>&1 | sed -n 2p | sed "s/.*packet: *//"
ls-remote< version 2
```

`protocol.version` set to 0 in one repository makes every transfer from it use the old protocol, which is the setting to reach for when a server misbehaves under v2. `-c protocol.version=2` on a single command overrides it without touching the configuration, and unsetting it puts the default back.

The version is negotiated downwards, never upwards: a v2 client gets a v0 conversation from a v0 server, and asking for a version the other end does not know costs nothing but the old behaviour. [[hosting-and-transports]] is where the server side of that choice lives; over HTTP the same request travels as a `Git-Protocol` header instead of extra bytes after the NUL.

## Practice

```task
id: v2-compare-the-handshakes
title: Tell the versions apart
goal: |
  A Git daemon is listening on `127.0.0.1:9428` in `~/lab/protocols-and-negotiation/handshake`.

  Run `git ls-remote` against it three times, once for each protocol version, and look only at the server's first packet. Write four files in the lab directory:

  - `v0.txt`: the ref name in version 0's first packet, without the capability list that follows the NUL;
  - `v1.txt`: version 1's first packet, without the `ls-remote<` prefix;
  - `v2.txt`: version 2's first packet, without the prefix;
  - `symref.txt`: the `symref-target:` field version 2 puts on the `HEAD` ref line.
hints:
  - '`GIT_TRACE_PACKET=1 ... 2>&1 | sed -n 2p` is the server''s first packet, and `sed "s/.*packet: *//"` trims the trace prefix.'
  - 'In the trace a NUL is printed as a backslash followed by a zero, so `sed "s/[\].*//"` cuts the capability list off.'
  - '`grep -o "symref-target:[^ ]*"` picks the annotation out of the v2 ref line.'
checks:
  - name: Version 0 opens with a ref
    run: "cd /home/learner/lab/protocols-and-negotiation/handshake && cat v0.txt"
    expect: "HEAD"
  - name: Version 1 announces itself
    run: "cd /home/learner/lab/protocols-and-negotiation/handshake && cat v1.txt"
    expect: "version 1"
  - name: So does version 2
    run: "cd /home/learner/lab/protocols-and-negotiation/handshake && cat v2.txt"
    expect: "version 2"
  - name: The symref moved onto the ref line
    run: "cd /home/learner/lab/protocols-and-negotiation/handshake && cat symref.txt"
    expect: "symref-target:refs/heads/main"
setup: |
  V2_DIR=/home/learner/lab/protocols-and-negotiation/handshake
  V2_PORT=9428
  @include shared/v2-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/handshake
  GIT_TRACE_PACKET=1 git -c protocol.version=0 ls-remote git://127.0.0.1:9428/yard.git 2>&1 | sed -n 2p | sed "s/.*packet: *//" | awk '{print $3}' | sed "s/[\].*//" > v0.txt
  GIT_TRACE_PACKET=1 git -c protocol.version=1 ls-remote git://127.0.0.1:9428/yard.git 2>&1 | sed -n 2p | sed "s/.*packet: *//" | cut -d" " -f2- > v1.txt
  GIT_TRACE_PACKET=1 git -c protocol.version=2 ls-remote git://127.0.0.1:9428/yard.git 2>&1 | sed -n 2p | sed "s/.*packet: *//" | cut -d" " -f2- > v2.txt
  GIT_TRACE_PACKET=1 git -c protocol.version=2 ls-remote git://127.0.0.1:9428/yard.git 2>&1 | grep -o "symref-target:[^ ]*" > symref.txt
  cat v0.txt v1.txt v2.txt symref.txt
```

```task
id: v2-filter-the-refs
title: Move the filtering to the server
goal: |
  A Git daemon is listening on `127.0.0.1:9429` in `~/lab/protocols-and-negotiation/prefix`.

  Ask it for branches only, under both version 0 and version 2, and show where the filtering happens. Write four files in the lab directory:

  - `v0lines.txt`: how many ref lines the server sent under version 0;
  - `v2lines.txt`: how many it sent under version 2;
  - `prefix.txt`: the `ref-prefix` argument version 2 sent, without the trace prefix;
  - `output.txt`: the ref names `git ls-remote --heads` printed, which must be the same either way.
hints:
  - 'A ref line in the trace is a received packet whose payload starts with a forty-character object name.'
  - 'The `ref-prefix` line is a sent packet among the `ls-refs` arguments.'
  - '`git ls-remote` prints the object name and the ref name separated by a tab.'
checks:
  - name: Version 0 sends everything
    run: "cd /home/learner/lab/protocols-and-negotiation/prefix && cat v0lines.txt"
    expect: "5"
  - name: Version 2 sends two
    run: "cd /home/learner/lab/protocols-and-negotiation/prefix && cat v2lines.txt"
    expect: "2"
  - name: The argument that did it
    run: "cd /home/learner/lab/protocols-and-negotiation/prefix && cat prefix.txt"
    expect: "ref-prefix refs/heads/"
  - name: The answer is the same
    run: "cd /home/learner/lab/protocols-and-negotiation/prefix && cat output.txt"
    expect: |
      refs/heads/main
      refs/heads/specials
setup: |
  V2_DIR=/home/learner/lab/protocols-and-negotiation/prefix
  V2_PORT=9429
  @include shared/v2-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/prefix
  GIT_TRACE_PACKET=1 git -c protocol.version=0 ls-remote --heads git://127.0.0.1:9429/yard.git 2>&1 | grep -c "ls-remote< [0-9a-f]\{40\}" > v0lines.txt
  GIT_TRACE_PACKET=1 git -c protocol.version=2 ls-remote --heads git://127.0.0.1:9429/yard.git 2>&1 | grep -c "ls-remote< [0-9a-f]\{40\}" > v2lines.txt
  GIT_TRACE_PACKET=1 git -c protocol.version=2 ls-remote --heads git://127.0.0.1:9429/yard.git 2>&1 | sed "s/.*packet: *//" | grep "^ls-remote> ref-prefix" | cut -d" " -f2- > prefix.txt
  git -c protocol.version=2 ls-remote --heads git://127.0.0.1:9429/yard.git | cut -f2 > output.txt
  cat v0lines.txt v2lines.txt prefix.txt output.txt
```

```task
id: v2-read-a-clone
title: Read a clone off the wire
goal: |
  A Git daemon is listening on `127.0.0.1:9430` in `~/lab/protocols-and-negotiation/sections`.

  Clone from it with packet tracing on, saving the trimmed trace as `clone.txt`, then describe the fetch request and the response. Write four files in the lab directory:

  - `command.txt`: the line that names the command being called;
  - `wants.txt`: how many `want` arguments the client sent;
  - `last.txt`: the last argument before the request's flush;
  - `section.txt`: the name of the first section in the response.
hints:
  - 'Clone into a directory you remove first, so the task can be run again: `rm -rf fresh` then `git clone`.'
  - '`sed "s/.*packet: *//"` leaves lines like `clone> want <oid>`, which `grep -c` and `cut` can read.'
  - 'The response starts at the first received packet after the fetch request, and a section name is a single word, such as `packfile`.'
checks:
  - name: It calls the fetch command
    run: "cd /home/learner/lab/protocols-and-negotiation/sections && cat command.txt"
    expect: "command=fetch"
  - name: Four wants
    run: "cd /home/learner/lab/protocols-and-negotiation/sections && cat wants.txt"
    expect: "4"
  - name: And no negotiation
    run: "cd /home/learner/lab/protocols-and-negotiation/sections && cat last.txt"
    expect: "done"
  - name: The response is a packfile
    run: "cd /home/learner/lab/protocols-and-negotiation/sections && cat section.txt"
    expect: "packfile"
setup: |
  V2_DIR=/home/learner/lab/protocols-and-negotiation/sections
  V2_PORT=9430
  @include shared/v2-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/sections
  rm -rf fresh
  GIT_TRACE_PACKET=1 git -c protocol.version=2 clone -q git://127.0.0.1:9430/yard.git fresh 2>&1 | sed "s/.*packet: *//" > clone.txt
  grep -o "command=fetch" clone.txt | head -1 > command.txt
  grep -c "^clone> want " clone.txt > wants.txt
  grep "^clone> " clone.txt | sed -n '/command=fetch/,$p' | grep -v "0000" | tail -1 | cut -d" " -f2 > last.txt
  sed -n '/command=fetch/,$p' clone.txt | grep "^clone< " | head -1 | cut -d" " -f2 > section.txt
  cat command.txt wants.txt last.txt section.txt
```

```task
id: v2-choose-the-version
title: Choose a version and prove it
goal: |
  A Git daemon is listening on `127.0.0.1:9431` in `~/lab/protocols-and-negotiation/choose`, and the lab has a clone of it in `work`.

  Working inside `work`, show which version is in use and change it. Write four files in the lab directory above `work`:

  - `../unset.txt`: the exit status of `git config get protocol.version` before you change anything;
  - `../forced.txt`: the server's first packet when you force version 1 for one command;
  - `../configured.txt`: the ref name in the server's first packet after setting `protocol.version` to 0 in the repository;
  - `../back.txt`: the server's first packet after unsetting it again.
hints:
  - '`git config get` exits 1 when the key is not set, and prints nothing.'
  - '`git config set --local` and `git config unset --local` write and remove the repository setting.'
  - 'Under version 0 the first packet is a ref line, so trim it the way you did in the first task.'
checks:
  - name: Unset means default
    run: "cd /home/learner/lab/protocols-and-negotiation/choose && cat unset.txt"
    expect: "1"
  - name: Forced for one command
    run: "cd /home/learner/lab/protocols-and-negotiation/choose && cat forced.txt"
    expect: "version 1"
  - name: Configured for the repository
    run: "cd /home/learner/lab/protocols-and-negotiation/choose && cat configured.txt"
    expect: "HEAD"
  - name: And back to the default
    run: "cd /home/learner/lab/protocols-and-negotiation/choose && cat back.txt"
    expect: "version 2"
setup: |
  V2_DIR=/home/learner/lab/protocols-and-negotiation/choose
  V2_PORT=9431
  @include shared/v2-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/choose/work
  git config get protocol.version > /dev/null 2>&1
  echo $? > ../unset.txt
  GIT_TRACE_PACKET=1 git -c protocol.version=1 ls-remote git://127.0.0.1:9431/yard.git 2>&1 | sed -n 2p | sed "s/.*packet: *//" | cut -d" " -f2- > ../forced.txt
  git config set --local protocol.version 0
  GIT_TRACE_PACKET=1 git ls-remote git://127.0.0.1:9431/yard.git 2>&1 | sed -n 2p | sed "s/.*packet: *//" | awk '{print $3}' | sed "s/[\].*//" > ../configured.txt
  git config unset --local protocol.version
  GIT_TRACE_PACKET=1 git ls-remote git://127.0.0.1:9431/yard.git 2>&1 | sed -n 2p | sed "s/.*packet: *//" | cut -d" " -f2- > ../back.txt
  cat ../unset.txt ../forced.txt ../configured.txt ../back.txt
```

```quiz
id: v2-what-changed
question: "What is the structural difference between the v0 and v2 ref advertisements?"
options:
  - id: a
    text: "v0 sends every ref before the client speaks; v2 sends a list of commands, and refs arrive only if the client calls `ls-refs`"
    correct: true
  - id: b
    text: "v2 compresses the advertisement, so the same refs arrive in fewer bytes"
  - id: c
    text: "v2 sends the refs in a packfile instead of as pkt-lines"
  - id: d
    text: "v0 advertises branches only, while v2 advertises branches and tags in separate messages"
explanation: |
  The v2 advertisement is a capability list naming commands — `ls-refs` and `fetch` — with the options each one takes. Nothing about the repository's refs is sent until the client asks, which is what lets a client that only wants one branch avoid paying for the whole namespace.
```

```quiz
id: v2-delimiter-packet
question: "In a v2 request, what separates the command's capabilities from its arguments?"
options:
  - id: a
    text: "A `0001` delimiter packet"
    correct: true
  - id: b
    text: "A `0000` flush packet, the same one that ends the request"
  - id: c
    text: "A blank pkt-line, `0004`"
  - id: d
    text: "Nothing — arguments are recognised by their keywords, such as `want` and `ref-prefix`"
explanation: |
  v2 adds the delimiter packet `0001` for exactly this: one message with two parts. The flush `0000` still ends the whole message, and `0002` marks the end of a response. Those three are the only packets whose length field is not a real length.
```

```quiz
id: v2-ref-prefix
question: "`git ls-remote --heads` prints the same two branches under both protocol versions. What did `ref-prefix` change?"
options:
  - id: a
    text: "Where the filtering happened — under v2 the server sent two ref lines instead of five, so the saving is in the transfer, not the output"
    correct: true
  - id: b
    text: "Nothing; `ref-prefix` is advisory and servers are free to ignore it"
  - id: c
    text: "The order of the refs, which v2 sorts by prefix before sending"
  - id: d
    text: "The peeling of tags, which only happens for refs matching the prefix"
explanation: |
  Under v0 the whole advertisement arrives and the client discards what it did not ask for. Under v2 the client says `ref-prefix refs/heads/` and the server sends matching refs only. The visible answer is identical, which is why this is easy to miss and worth measuring in the trace.
```

```quiz
id: v2-clone-has-no-haves
question: "Why does the clone's `fetch` request end with `done` and get no `acknowledgments` section back?"
options:
  - id: a
    text: "An empty repository has nothing to offer, so there is nothing to negotiate and the client says so"
    correct: true
  - id: b
    text: "`done` disables the acknowledgments section for the rest of the connection"
  - id: c
    text: "Clones always use version 0 semantics inside a v2 session"
  - id: d
    text: "The server sends acknowledgments only when the `wait-for-done` capability was requested"
explanation: |
  Negotiation exists to find commits both sides have. A clone has none, so it sends `want` lines, finishes with `done`, and the server goes straight to the `packfile` section. The incremental fetch in the same lesson sends `have` lines and gets `acknowledgments`, `ACK` and `ready` before the pack.
```
