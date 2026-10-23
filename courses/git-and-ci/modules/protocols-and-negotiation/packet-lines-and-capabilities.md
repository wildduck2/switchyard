---
id: packet-lines-and-capabilities
title: "Packet lines and capabilities"
summary: "Every Git transfer is a conversation in one format: the packet line, four hexadecimal digits of length followed by that many bytes. This lesson runs a Git daemon on the loopback address, watches `git ls-remote` talk to it with `GIT_TRACE_PACKET=1`, then reads the same bytes by hand with `nc` and checks both against what `git help protocol-common` and `git help protocol-capabilities` promise."
minutes: 90
objectives:
  - "Serve a repository on the loopback address with `git daemon` and list its refs over `git://`"
  - "Read a packet trace with `GIT_TRACE_PACKET=1` and tell the two directions apart"
  - "Find the capability list the server advertises and read its parameterised entries"
  - "Send the request line by hand with `nc` and decode the length prefixes in the reply"
  - "Check what you measured against the pkt-line grammar in `git help protocol-common`"
  - "Look a capability up in `git help protocol-capabilities` instead of guessing"
  - "Compare what `git-upload-pack` advertises with what `git-receive-pack` advertises"
  - "Recognise the error packet a server sends for a repository it will not serve"
sources:
  - title: "gitprotocol-common(5)"
    url: https://git-scm.com/docs/gitprotocol-common
  - title: "gitprotocol-capabilities(5)"
    url: https://git-scm.com/docs/gitprotocol-capabilities
  - title: "git-ls-remote(1)"
    url: https://git-scm.com/docs/git-ls-remote
resources:
  - title: "git-daemon(1)"
    url: https://git-scm.com/docs/git-daemon
    kind: reference
    note: "`--export-all` and `--informative-errors` are what make this lab readable."
  - title: "gitprotocol-pack(5)"
    url: https://git-scm.com/docs/gitprotocol-pack
    kind: reference
    note: "The fetch and push conversations that sit on top of these packets."
---

## A server you can hear

```console runnable
$ ls
daemon.pid
srv
work

$ ss -ltn | grep 9420
LISTEN 0      5          127.0.0.1:9420       0.0.0.0:*

$ git ls-remote git://127.0.0.1:9420/yard.git
8bf9f0d7c0eaa487c11d7ba82648de61f9ec5702	HEAD
8bf9f0d7c0eaa487c11d7ba82648de61f9ec5702	refs/heads/main
4569c7862eb04008aec81321bc314b70f767e091	refs/heads/specials
2157be88276f121bfae9a377629b8a26479f43a3	refs/tags/v1
8bf9f0d7c0eaa487c11d7ba82648de61f9ec5702	refs/tags/v1^{}

$ git ls-remote --symref git://127.0.0.1:9420/yard.git | head -2
ref: refs/heads/main	HEAD
8bf9f0d7c0eaa487c11d7ba82648de61f9ec5702	HEAD
```

The lab has a bare repository under `srv`, a clone of it in `work`, and a `git daemon` listening on `127.0.0.1:9420` with that `srv` directory as its base path. Nothing leaves the machine: the daemon is bound to the loopback address, which is what makes it safe to poke at. [[hosting-and-transports]] sets the daemon up properly; here it is only a mouth to listen to.

`git ls-remote` over `git://` prints five lines — `HEAD`, two branches, the tag `v1` and the commit that tag points at. `--symref` adds one more line at the top saying `HEAD` is `refs/heads/main`. Both of those answers arrived in the same handful of bytes, and the rest of this lesson is about those bytes.

## The exchange, one packet at a time

```console runnable
$ GIT_TRACE_PACKET=1 git -c protocol.version=0 ls-remote git://127.0.0.1:9420/yard.git 2>&1 | head -1 | cut -c1-76
21:12:44.617438 pkt-line.c:85           packet:    ls-remote> git-upload-pac

$ GIT_TRACE_PACKET=1 git -c protocol.version=0 ls-remote git://127.0.0.1:9420/yard.git 2>&1 | sed "s/.*packet: *//" | cut -c1-58 | head -8
ls-remote> git-upload-pack /yard.git\0host=127.0.0.1:9420\
ls-remote< 8bf9f0d7c0eaa487c11d7ba82648de61f9ec5702 HEAD\0
ls-remote< 8bf9f0d7c0eaa487c11d7ba82648de61f9ec5702 refs/h
ls-remote< 4569c7862eb04008aec81321bc314b70f767e091 refs/h
ls-remote< 2157be88276f121bfae9a377629b8a26479f43a3 refs/t
ls-remote< 8bf9f0d7c0eaa487c11d7ba82648de61f9ec5702 refs/t
ls-remote< 0000
ls-remote> 0000
```

`GIT_TRACE_PACKET=1` prints every packet Git sends or receives. Each line starts with a timestamp, the source file that logged it, the word `packet:`, the name of the program doing the talking, and then `>` for sent or `<` for received. The first command shows a line in full; from here on the output is trimmed to the part that matters with a `sed` that throws away everything up to `packet:` and a `cut` that keeps the first fifty-eight columns.

Read the trimmed exchange from the top. The client sends one packet — the service name, the path, and a `host` parameter, with the `\0` in the trace standing for a NUL byte that separates them. The server answers with six packets: five ref lines and a `0000`. Then the client sends `0000` of its own and hangs up, because `ls-remote` wanted nothing but the list.

Two things are worth noticing. The first server packet is longer than the others — the `\0` after `HEAD` is where the capability list starts, and the trimmed view cuts it off. And the `0000` is not an empty line; it is a packet whose length field is zero, which is how one side says *that is the end of this list*.

## What the server said it can do

```console runnable
$ GIT_TRACE_PACKET=1 git -c protocol.version=0 ls-remote git://127.0.0.1:9420/yard.git 2>&1 | sed -n "2p" | sed "s/.*[\]0//" | tr " " "\n" > caps.txt

$ wc -l < caps.txt
15

$ head -9 caps.txt
multi_ack
thin-pack
side-band
side-band-64k
ofs-delta
shallow
deepen-since
deepen-not
deepen-relative

$ grep "=" caps.txt
symref=HEAD:refs/heads/main
object-format=sha1
agent=git/2.53.0-Linux
```

Take the second trace line, throw away everything up to and including the `\0`, and split the remainder on spaces: fifteen capabilities. Most are bare words the two sides either both know or do not. Three carry a parameter after an `=`:

- `symref=HEAD:refs/heads/main` is how `git ls-remote --symref` knew the answer two blocks ago, and how `git clone` picks the branch to check out without a second round trip;
- `object-format=sha1` names the hash the repository uses, which is the handshake that keeps a SHA-256 repository from being fetched as if it were SHA-1;
- `agent=git/2.53.0-Linux` is the other side's version, offered for diagnostics and, by the specification, never to be used for deciding behaviour.

The rest are the switches for everything that follows: `multi_ack` and `multi_ack_detailed` for negotiation, `shallow` and the three `deepen-` entries for shallow history, `side-band` and `side-band-64k` for multiplexing progress with pack data, `thin-pack` and `ofs-delta` for how the pack is built, `no-progress` and `include-tag`.

The capability list is advertised, not negotiated: the server says what it supports, and the client picks from that list in the request it sends back. A client that asks for something the server never advertised is a client sending a protocol error.

## The same bytes, by hand

```console runnable
$ printf "git-upload-pack /yard.git\0host=127.0.0.1\0" | wc -c
41

$ printf "%04x\n" $((41 + 4))
002d

$ { printf "002d"; printf "git-upload-pack /yard.git\0host=127.0.0.1\0"; printf "0000"; } | nc 127.0.0.1 9420 > adv.bin

$ wc -c < adv.bin
514

$ head -c 4 adv.bin; print
0109

$ L=$(printf "%d" 0x$(head -c 4 adv.bin)); print "$L"
265

$ head -c "$L" adv.bin | tail -c +5 | tr "\0" "\n" | head -1
8bf9f0d7c0eaa487c11d7ba82648de61f9ec5702 HEAD

$ head -c "$L" adv.bin | tail -c +5 | tr "\0" "\n" | tail -1 | tr " " "\n" | head -3
multi_ack
thin-pack
side-band

$ tail -c +$((L + 1)) adv.bin | cut -c1-4
003d
0041
003a
003d
0000

$ tail -c +$((L + 1)) adv.bin | cut -c5-
8bf9f0d7c0eaa487c11d7ba82648de61f9ec5702 refs/heads/main
4569c7862eb04008aec81321bc314b70f767e091 refs/heads/specials
2157be88276f121bfae9a377629b8a26479f43a3 refs/tags/v1
8bf9f0d7c0eaa487c11d7ba82648de61f9ec5702 refs/tags/v1^{}


$ tail -c 4 adv.bin; print
0000
```

Nothing about this requires Git on the client side. The request is one packet: the payload is `git-upload-pack /yard.git`, a NUL, `host=127.0.0.1`, another NUL — forty-one bytes — so the length field is forty-five, which is `002d` in hexadecimal. Send that down a socket with `nc`, follow it with a `0000` so the server knows the conversation is over, and the whole advertisement comes back: five hundred and fourteen bytes.

Now take it apart. The first four bytes are `0109`, which is 265 in decimal, so the first packet is 265 bytes including those four. Reading 265 bytes and skipping the length field gives a payload that splits on its NUL into the `HEAD` ref line and the capability list from the previous block. Everything after byte 265 is the rest of the advertisement, and because each ref packet ends with a line feed, `cut` reads them as lines: four prefixes — `003d`, `0041`, `003a`, `003d` — and a final `0000`.

Check one of those by hand. `003d` is 61, and the packet it labels is four bytes of length, forty of object name, one space, fifteen of `refs/heads/main` and one line feed: sixty-one. The prefix counts itself.

Cutting the prefixes off the front prints the four ref lines, followed by one empty line — the flush packet, which has a length and nothing else. The last four bytes of the file are `0000`, which is where the advertisement ends.

## What the specification promises

```console runnable
$ MANWIDTH=78 git help protocol-common | col -bx | sed -n "/A pkt-line is a variable/,+3p"
       A pkt-line is a variable length binary string. The first four bytes of
       the line, the pkt-len, indicates the total length of the line, in
       hexadecimal. The pkt-len includes the 4 bytes used to contain the
       length's hexadecimal representation.

$ MANWIDTH=78 git help protocol-common | col -bx | sed -n "/pkt-line     =  data-pkt/,/flush-pkt    =/p"
             pkt-line     =  data-pkt / flush-pkt

             data-pkt     =  pkt-len pkt-payload
             pkt-len      =  4*(HEXDIG)
             pkt-payload  =  (pkt-len - 4)*(OCTET)

             flush-pkt    = "0000"

$ MANWIDTH=78 git help protocol-common | col -bx | sed -n "/A pkt-line with a length field of 0/,+2p"
       A pkt-line with a length field of 0 ("0000"), called a flush-pkt, is a
       special case and MUST be handled differently than an empty pkt-line
       ("0004").

$ MANWIDTH=78 git help protocol-common | col -bx | grep -c "65516"
2
```

None of that was folklore. `git help protocol-common` is the pkt-line format, installed with Git, and it says the four leading bytes are the total length in hexadecimal *including* the four bytes that hold it — the thing we just measured. The grammar underneath is four lines long: a pkt-line is a data packet or a flush packet, a data packet is a length followed by length-minus-four bytes, and a flush packet is the literal `0000`.

The page is careful about one distinction that catches people out: a flush packet is not an empty packet. `0000` is a signal; `0004` would be a packet with a zero-byte payload, and the page says implementations should not send one. The maximum payload is 65516 bytes, mentioned twice on the page, which is why a long side-band stream arrives as many packets rather than one enormous one.

## What a capability means

```console runnable
$ MANWIDTH=78 git help protocol-capabilities | col -bx | grep -n "^[A-Z]" | sed -n "4,12p"
9:DESCRIPTION
44:MULTI_ACK
82:MULTI_ACK_DETAILED
87:NO-DONE
98:THIN-PACK
122:SIDE-BAND, SIDE-BAND-64K
155:OFS-DELTA
160:AGENT
172:OBJECT-FORMAT

$ MANWIDTH=78 git help protocol-capabilities | col -bx | sed -n "/^OFS-DELTA/,+3p"
OFS-DELTA
       The server can send, and the client can understand, PACKv2 with delta
       referring to its base by position in pack rather than by an obj-id.
       That is, they can send/read OBJ_OFS_DELTA (aka type 6) in a packfile.

$ MANWIDTH=78 git help protocol-capabilities | col -bx | sed -n "/^SYMREF/,+5p"
SYMREF
       This parameterized capability is used to inform the receiver which
       symbolic ref points to which ref; for example,
       "symref=HEAD:refs/heads/master" tells the receiver that HEAD points to
       master. This capability can be repeated to represent multiple symrefs.
```

`git help protocol-capabilities` has one section per capability, and the section headers alone are a useful index. Look up `ofs-delta` and the answer is three lines: the pack may contain deltas that refer to their base by position in the pack rather than by object name — the `OBJ_OFS_DELTA` encoding from [[packs-and-performance]]. Look up `symref` and the page explains the parameter format and says servers should include it for `HEAD`.

This is the habit worth taking from the lesson. A capability name in a trace is a lookup, not a guess: the page is on the machine, it is one command away, and it is the same text the people implementing the other end of the connection are reading.

## The other service

```console runnable
$ GIT_TRACE_PACKET=1 git -C work -c protocol.version=0 push -q --dry-run ../srv/yard.git main 2>&1 | sed "s/.*packet: *//" | cut -c1-58 | head -5
receive-pack> 8bf9f0d7c0eaa487c11d7ba82648de61f9ec5702 ref
receive-pack> 4569c7862eb04008aec81321bc314b70f767e091 ref
receive-pack> 2157be88276f121bfae9a377629b8a26479f43a3 ref
receive-pack> 0000
push< 8bf9f0d7c0eaa487c11d7ba82648de61f9ec5702 refs/heads/

$ GIT_TRACE_PACKET=1 git -C work -c protocol.version=0 push -q --dry-run ../srv/yard.git main 2>&1 | sed -n "1p" | sed "s/.*[\]0//" | tr " " "\n" | sort > rp.txt

$ sort caps.txt > up.txt; comm -13 up.txt rp.txt
atomic
delete-refs
quiet
report-status
report-status-v2

$ comm -12 up.txt rp.txt
agent=git/2.53.0-Linux
object-format=sha1
ofs-delta
side-band-64k

$ comm -23 up.txt rp.txt | head -4
deepen-not
deepen-relative
deepen-since
include-tag
```

Fetching talks to `git-upload-pack`. Pushing talks to `git-receive-pack`, which advertises its refs the same way and its own set of capabilities. A dry-run push to the bare repository shows it: three ref packets, a flush, and then the same packets read back by the `push` process on the other side of the pipe.

Sorting both capability lists and comparing them separates three groups. Only `receive-pack` offers `atomic`, `delete-refs`, `quiet`, `report-status` and `report-status-v2` — all of them about applying updates and reporting what happened to each ref. Both offer `ofs-delta`, `side-band-64k`, `object-format=sha1` and the agent string, because pack encoding and multiplexing are the same problem in both directions. Everything else — `deepen-not`, `deepen-relative`, `deepen-since`, `include-tag` and the rest — belongs to fetching, where the client is choosing how much history to ask for.

The shape of the conversation is identical. Only the vocabulary changes with the direction.

## An error is a packet too

```console runnable
$ GIT_TRACE_PACKET=1 git -c protocol.version=0 ls-remote git://127.0.0.1:9420/missing.git 2>&1 | sed "s/.*packet: *//" | head -3
ls-remote> git-upload-pack /missing.git\0host=127.0.0.1:9420\0
ls-remote< ERR no such repository: /missing.git
fatal: remote error: no such repository: /missing.git

$ git ls-remote git://127.0.0.1:9420/missing.git > /dev/null 2>&1; print "status $?"
status 128
```

Ask the daemon for a repository it does not have. The request goes out as usual, and the answer is a single packet beginning with `ERR`, which Git turns into `fatal: remote error:` and an exit status of 128. The text after `ERR` is only that informative because the daemon was started with `--informative-errors`; without it the server is deliberately vague, so that a stranger cannot map which repositories exist by probing names.

That is the whole protocol in miniature: one framing rule, a list of what each side can do, and packets all the way down — including the ones that carry bad news.

## Practice

```task
id: pkt-read-the-advertisement
title: Read the advertisement by hand
goal: |
  A Git daemon is listening on `127.0.0.1:9421` in `~/lab/protocols-and-negotiation/wire`, serving the bare repository `yard.git`.

  Without using `git` to talk to it, send the `git-upload-pack` request for `/yard.git` with `nc` and save the reply as `adv.bin`, then take it apart. Write four files in the lab directory:

  - `first.txt`: the ref name in the first packet;
  - `prefixes.txt`: the four-character length prefix of every packet after the first, one per line;
  - `refs.txt`: the ref names those packets carry, one per line;
  - `flush.txt`: the last four bytes of the reply.
hints:
  - 'The request payload is `git-upload-pack /yard.git`, a NUL, `host=127.0.0.1`, a NUL; prefix it with its own length in four hexadecimal digits, and send `0000` after it so the server closes the connection.'
  - '`printf "%d" 0x$(head -c 4 adv.bin)` turns the first length prefix into a number you can feed to `head -c`.'
  - 'Each ref packet ends with a line feed, so `cut -c1-4` and `cut -c5-` read the prefixes and the payloads as lines.'
checks:
  - name: The first packet is HEAD
    run: "cd /home/learner/lab/protocols-and-negotiation/wire && cat first.txt"
    expect: "HEAD"
  - name: Four packets and a flush
    run: "cd /home/learner/lab/protocols-and-negotiation/wire && cat prefixes.txt"
    expect: |
      003d
      0041
      003a
      003d
      0000
  - name: The refs they carry
    run: "cd /home/learner/lab/protocols-and-negotiation/wire && cat refs.txt"
    expect: |
      refs/heads/main
      refs/heads/specials
      refs/tags/v1
      refs/tags/v1^{}
  - name: It ends with a flush packet
    run: "cd /home/learner/lab/protocols-and-negotiation/wire && cat flush.txt"
    expect: "0000"
setup: |
  PKT_DIR=/home/learner/lab/protocols-and-negotiation/wire
  PKT_PORT=9421
  @include shared/pkt-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/wire
  { printf "002d"; printf "git-upload-pack /yard.git\0host=127.0.0.1\0"; printf "0000"; } | nc 127.0.0.1 9421 > adv.bin
  L=$(printf "%d" 0x$(head -c 4 adv.bin))
  head -c "$L" adv.bin | tail -c +5 | tr "\0" "\n" | head -1 | cut -d" " -f2 > first.txt
  tail -c +$((L + 1)) adv.bin | cut -c1-4 > prefixes.txt
  tail -c +$((L + 1)) adv.bin | cut -c5- | awk 'NF == 2 {print $2}' > refs.txt
  { tail -c 4 adv.bin; echo; } > flush.txt
  cat first.txt prefixes.txt refs.txt flush.txt
```

```task
id: pkt-list-the-capabilities
title: List what the server offers
goal: |
  A Git daemon is listening on `127.0.0.1:9422` in `~/lab/protocols-and-negotiation/caps`.

  Run `git ls-remote` against it with packet tracing on, take the capability list out of the server's first packet, and write one capability per line to `caps.txt`. Then answer four questions with four files in the lab directory:

  - `symref.txt`: the capability that names the branch `HEAD` points at;
  - `format.txt`: the capability that names the object format;
  - `sideband.txt`: the 64k side-band capability, if it is offered;
  - `params.txt`: how many capabilities carry a parameter after an `=`.
hints:
  - 'Force the old protocol with `git -c protocol.version=0` so the capabilities arrive on the first ref line.'
  - 'The trace writes a NUL as a backslash followed by a zero; `sed "s/.*[\]0//"` throws away everything up to it.'
  - 'Splitting on spaces with `tr " " "\n"` puts one capability on each line.'
checks:
  - name: The symref capability
    run: "cd /home/learner/lab/protocols-and-negotiation/caps && cat symref.txt"
    expect: "symref=HEAD:refs/heads/main"
  - name: The object format
    run: "cd /home/learner/lab/protocols-and-negotiation/caps && cat format.txt"
    expect: "object-format=sha1"
  - name: The wide side-band
    run: "cd /home/learner/lab/protocols-and-negotiation/caps && cat sideband.txt"
    expect: "side-band-64k"
  - name: Three carry a parameter
    run: "cd /home/learner/lab/protocols-and-negotiation/caps && cat params.txt"
    expect: "3"
setup: |
  PKT_DIR=/home/learner/lab/protocols-and-negotiation/caps
  PKT_PORT=9422
  @include shared/pkt-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/caps
  GIT_TRACE_PACKET=1 git -c protocol.version=0 ls-remote git://127.0.0.1:9422/yard.git 2>&1 | sed -n "2p" | sed "s/.*[\]0//" | tr " " "\n" > caps.txt
  grep "^symref=" caps.txt > symref.txt
  grep "^object-format=" caps.txt > format.txt
  grep -x "side-band-64k" caps.txt > sideband.txt
  grep -c "=" caps.txt > params.txt
  cat symref.txt format.txt sideband.txt params.txt
```

```task
id: pkt-match-the-spec
title: Match the wire to the specification
goal: |
  A Git daemon is listening on `127.0.0.1:9423` in `~/lab/protocols-and-negotiation/spec`.

  Show that the pkt-line rule in the manual is the rule the server actually follows. Write four files in the lab directory:

  - `grammar.txt`: the flush-pkt line of the grammar in `git help protocol-common`, with runs of spaces squeezed to one and no leading space;
  - `wire.txt`: the last four bytes of an advertisement you fetch with `nc`;
  - `declared.txt`: the length the second packet of that advertisement declares, in decimal;
  - `actual.txt`: how many bytes that packet actually occupies.
hints:
  - '`col -bx` turns the formatted manual page into plain text with spaces instead of tabs.'
  - 'The grammar line reads `flush-pkt    = "0000"`; `tr -s " "` squeezes the run of spaces.'
  - 'The second packet starts right after the first, so skip the first packet with `tail -c +` and read one line.'
checks:
  - name: The grammar says 0000
    run: "cd /home/learner/lab/protocols-and-negotiation/spec && cat grammar.txt"
    expect: 'flush-pkt = "0000"'
  - name: And so does the wire
    run: "cd /home/learner/lab/protocols-and-negotiation/spec && cat wire.txt"
    expect: "0000"
  - name: The packet declares 61 bytes
    run: "cd /home/learner/lab/protocols-and-negotiation/spec && cat declared.txt"
    expect: "61"
  - name: And occupies 61 bytes
    run: "cd /home/learner/lab/protocols-and-negotiation/spec && cat actual.txt"
    expect: "61"
setup: |
  PKT_DIR=/home/learner/lab/protocols-and-negotiation/spec
  PKT_PORT=9423
  @include shared/pkt-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/spec
  MANWIDTH=78 git help protocol-common | col -bx | grep "flush-pkt  *=" | tr -s " " | sed "s/^ //" > grammar.txt
  { printf "002d"; printf "git-upload-pack /yard.git\0host=127.0.0.1\0"; printf "0000"; } | nc 127.0.0.1 9423 > adv.bin
  { tail -c 4 adv.bin; echo; } > wire.txt
  L=$(printf "%d" 0x$(head -c 4 adv.bin))
  printf "%d\n" 0x$(tail -c +$((L + 1)) adv.bin | head -1 | cut -c1-4) > declared.txt
  tail -c +$((L + 1)) adv.bin | head -1 | wc -c > actual.txt
  cat grammar.txt wire.txt declared.txt actual.txt
```

```task
id: pkt-compare-the-services
title: Compare the two services
goal: |
  A Git daemon is listening on `127.0.0.1:9424` in `~/lab/protocols-and-negotiation/compare`, and the lab also has a clone in `work` and the bare repository in `srv`.

  Collect the capabilities `git-upload-pack` advertises over `git://` and the ones `git-receive-pack` advertises to a dry-run push, then compare the two sorted lists. Write four files in the lab directory:

  - `only-push.txt`: the capabilities only the push service offers, sorted;
  - `shared.txt`: the capabilities both offer, with the `agent=` line left out;
  - `symref.txt`: the symref capability, taken from the fetch-only side;
  - `thin.txt`: how many times `thin-pack` appears in the fetch-only list.
hints:
  - '`git push --dry-run` still opens the connection and reads the advertisement.'
  - 'Both lists come out of the same place: the first packet, after the NUL.'
  - '`comm` needs both inputs sorted; `-13` keeps what is only in the second file, `-12` what is in both, `-23` what is only in the first.'
checks:
  - name: Five push-only capabilities
    run: "cd /home/learner/lab/protocols-and-negotiation/compare && cat only-push.txt"
    expect: |
      atomic
      delete-refs
      quiet
      report-status
      report-status-v2
  - name: Three in common
    run: "cd /home/learner/lab/protocols-and-negotiation/compare && cat shared.txt"
    expect: |
      object-format=sha1
      ofs-delta
      side-band-64k
  - name: Symref is a fetch idea
    run: "cd /home/learner/lab/protocols-and-negotiation/compare && cat symref.txt"
    expect: "symref=HEAD:refs/heads/main"
  - name: So is thin-pack
    run: "cd /home/learner/lab/protocols-and-negotiation/compare && cat thin.txt"
    expect: "1"
setup: |
  PKT_DIR=/home/learner/lab/protocols-and-negotiation/compare
  PKT_PORT=9424
  @include shared/pkt-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/compare
  GIT_TRACE_PACKET=1 git -c protocol.version=0 ls-remote git://127.0.0.1:9424/yard.git 2>&1 | sed -n "2p" | sed "s/.*[\]0//" | tr " " "\n" | sort > up.txt
  GIT_TRACE_PACKET=1 git -C work -c protocol.version=0 push -q --dry-run ../srv/yard.git main 2>&1 | sed -n "1p" | sed "s/.*[\]0//" | tr " " "\n" | sort > rp.txt
  comm -13 up.txt rp.txt > only-push.txt
  comm -12 up.txt rp.txt | grep -v "^agent=" > shared.txt
  comm -23 up.txt rp.txt | grep "^symref=" > symref.txt
  comm -23 up.txt rp.txt | grep -c "^thin-pack" > thin.txt
  cat only-push.txt shared.txt symref.txt thin.txt
```

```quiz
id: pkt-what-the-length-counts
question: "A packet begins with the four bytes `003d`. How many bytes of payload follow the length field?"
options:
  - id: a
    text: "57 — the length is 61 and it counts the four bytes of the length field itself"
    correct: true
  - id: b
    text: "61 — the length field counts only what comes after it"
  - id: c
    text: "3d in hexadecimal, so 61 bytes of payload plus a line feed the length does not count"
  - id: d
    text: "It depends on the capability in use; `side-band-64k` changes how the length is read"
explanation: |
  `gitprotocol-common` is explicit: the pkt-len is the total length of the line in hexadecimal, and it includes the four bytes used to hold it. `003d` is 61 bytes on the wire, of which four are the prefix and 57 are payload — for a ref line, that is the forty-character object name, a space, the ref name and a trailing line feed.
```

```quiz
id: pkt-flush-is-not-empty
question: "What is the difference between a packet of `0000` and a packet of `0004`?"
options:
  - id: a
    text: "`0000` is a flush packet, a signal that a list has ended; `0004` would be a data packet with an empty payload, which implementations should not send"
    correct: true
  - id: b
    text: "They are two spellings of the same thing, and receivers treat them identically"
  - id: c
    text: "`0000` ends the connection, while `0004` ends the current list and keeps the connection open"
  - id: d
    text: "`0004` is the flush packet in protocol v2, and `0000` is the v0 spelling"
explanation: |
  The manual draws this line itself: a pkt-line with a length field of zero is a special case that must be handled differently from an empty pkt-line, and implementations should not send `0004`. A flush ends a list — the ref advertisement, a section of a v2 response — and the connection usually carries on afterwards.
```

```quiz
id: pkt-capability-direction
question: "A trace shows the server advertising `report-status-v2` and `delete-refs`, and no `deepen-since`. Which service is on the other end?"
options:
  - id: a
    text: "`git-receive-pack` — those capabilities are about applying ref updates and reporting the result, which is the push side"
    correct: true
  - id: b
    text: "`git-upload-pack` with shallow support turned off in the configuration"
  - id: c
    text: "Either one; the capability set depends on the transport rather than the service"
  - id: d
    text: "A protocol v2 server, which advertises the push capabilities to both sides"
explanation: |
  The two services advertise overlapping but distinct sets. `report-status`, `report-status-v2`, `delete-refs`, `quiet` and `atomic` come from `git-receive-pack`; the `deepen-` family, `include-tag`, `multi_ack`, `thin-pack` and `symref` come from `git-upload-pack`. The ones about pack encoding and multiplexing, such as `ofs-delta` and `side-band-64k`, appear on both.
```

```quiz
id: pkt-informative-errors
question: "The daemon in this lesson answers a request for a repository it does not serve with `ERR no such repository: /missing.git`. Why is that not the default behaviour?"
options:
  - id: a
    text: "Because a detailed error lets a stranger discover which repositories exist by trying names, so `--informative-errors` is opt-in"
    correct: true
  - id: b
    text: "Because the `ERR` packet is not part of the protocol and older clients cannot parse it"
  - id: c
    text: "Because sending it requires the client to have advertised the `report-status` capability first"
  - id: d
    text: "Because the daemon cannot tell a missing repository from an unexported one until the client sends a want line"
explanation: |
  `git daemon` defaults to a vague refusal precisely so that error text cannot be used to enumerate repository names on a public server. `--informative-errors` turns the useful message back on, which is right for a lab or an internal host and a decision worth making deliberately anywhere else.
```
