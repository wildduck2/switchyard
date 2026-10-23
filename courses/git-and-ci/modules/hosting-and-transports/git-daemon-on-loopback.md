---
id: git-daemon-on-loopback
title: The Git daemon
summary: "The Git protocol is the one transport with no authentication at all: a daemon on port 9418 hands out whatever it has been told to export, to anybody who can reach it. This lesson starts one on the loopback address, clones through a git:// URL, watches a push be refused, works out why a restart says the address is already in use, marks repositories as exportable one at a time, reads the daemon's own log, and then pins it to exact paths."
minutes: 55
objectives:
  - "Start git daemon on the loopback address with a base path, a pid file and detached"
  - "Clone and fetch through a git:// URL and explain what the URL's path is relative to"
  - "Explain why the daemon is read-only by default and what --enable=receive-pack would mean"
  - "Mark a single repository as exportable with git-daemon-export-ok"
  - "Read the daemon's refusals, both the vague default and the ones --informative-errors gives"
  - "Diagnose a bind failure on a port nothing is listening on, and fix it with --reuseaddr or another port"
  - "Read the daemon's log with --verbose and pin the repositories it serves with --strict-paths"
sources:
  - title: "Pro Git, The Protocols"
    url: https://git-scm.com/book/en/v2/Git-on-the-Server-The-Protocols
  - title: "Pro Git, Public Access"
    url: https://git-scm.com/book/en/v2/Git-on-the-Server-Public-Access
  - title: "git-daemon(1)"
    url: https://git-scm.com/docs/git-daemon
resources:
  - title: "git-daemon(1), --strict-paths and --base-path"
    url: https://git-scm.com/docs/git-daemon#Documentation/git-daemon.txt---strict-paths
    kind: reference
    note: "The exact rules for how a URL's path becomes a directory on the server."
  - title: "git-upload-pack(1)"
    url: https://git-scm.com/docs/git-upload-pack
    kind: reference
    note: "The program the daemon runs for every reader; the same one SSH runs."
---

## A service with no password

Every transport so far has had an account behind it: a file path with Unix permissions, an SSH key with a line in `authorized_keys`. The Git protocol has neither. A daemon listens on TCP port 9418, and anybody who can reach that port gets whatever the daemon has been told to export, with no name, no key and no password. There is no way to authenticate a `git://` client, which decides what it is for: public, read-only mirrors of things that are already public.

It is also the fastest of the transports, because nothing is encrypted and nothing is negotiated before the Git conversation starts. That is the whole bargain: speed and simplicity in exchange for no access control.

The lab has two bare repositories ready to serve and nothing serving them.

```console runnable
$ pwd
/home/learner/lab/hosting-and-transports/daemon

$ ls -A

$ ls /srv/git/daemon
attic.git
yard.git

$ git ls-remote /srv/git/daemon/yard.git
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	HEAD
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/heads/specials
edb3f1f82707a156392f5c639380d31693f35cfd	refs/tags/v1
aeb0449fb740e20ba15bd1254d4b85486a1bc5a5	refs/tags/v1^{}

$ ss -ltn sport = :9418
State Recv-Q Send-Q Local Address:Port Peer Address:Port
```

`ss -ltn` lists listening TCP sockets without resolving names, and the `sport = :9418` filter narrows it to the Git protocol's port. Only the heading comes back, so nothing is listening there yet.

## Starting it

One command starts the service.

```console runnable
$ git daemon --detach --pid-file=daemon.pid --listen=127.0.0.1 --base-path=/srv/git/daemon --export-all

$ ss -ltn sport = :9418
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      5          127.0.0.1:9418      0.0.0.0:*   

$ cat daemon.pid
963657

$ ps -o pid,user,comm -C git-daemon
    PID USER     COMMAND
 963657 learner  git-daemon
```

Each option earns its place:

- `--listen=127.0.0.1` binds the loopback address only, so nothing outside this machine can reach the port. Leave it out and the daemon binds every address the machine has.
- `--base-path=/srv/git/daemon` is the directory the URLs are relative to. A request for `/yard.git` becomes `/srv/git/daemon/yard.git`.
- `--export-all` serves every repository under that base path. Without it, each repository has to be marked, which is the next-to-last section of this lesson.
- `--detach` puts the daemon in the background and returns the prompt, the way a service starts.
- `--pid-file=daemon.pid` writes the daemon's process id to a file, which is how you stop it later. The file is relative to the directory you started it in.

`ss` now shows a socket in `LISTEN` on `127.0.0.1:9418`, with a backlog of 5. The pid in the file matches the one `ps` reports, and the `USER` column says `learner`: the daemon needs no privileges at all, because 9418 is above 1024 and the repositories are the learner's own. Port numbers below 1024 are the ones that would need root.

## Reading through a git:// URL

The URL is the scheme, the host, and a path relative to the base path.

```console runnable
$ git ls-remote git://127.0.0.1/yard.git
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	HEAD
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/heads/specials
edb3f1f82707a156392f5c639380d31693f35cfd	refs/tags/v1
aeb0449fb740e20ba15bd1254d4b85486a1bc5a5	refs/tags/v1^{}

$ git clone git://127.0.0.1/yard.git mine
Cloning into 'mine'...

$ git -C mine remote get-url origin
git://127.0.0.1/yard.git

$ git -C mine log --oneline -1
e709e20 Note the gate hour

$ git -C mine branch -r
  origin/HEAD -> origin/main
  origin/main
  origin/specials

$ git -C mine tag
v1
```

`git ls-remote` asks the server for its refs and prints them: the same five lines the repository shows through its file path. The clone brings main, the specials branch and the tag `v1`, and the remote URL it remembers is the `git://` one it was given.

The clone printed nothing but `Cloning into 'mine'...` here because its progress lines go to a terminal, and this capture has none. In your terminal you will see the counting and receiving lines as well.

## What the path in the URL means

The base path is a prefix, not a suggestion. Every path a client asks for is interpreted under it.

```console runnable
$ git ls-remote git://127.0.0.1/attic.git | head -1
e8c6ebdf1deb9f34f41b57b328fdd134b8881ec2	HEAD

$ git ls-remote git://127.0.0.1/srv/git/daemon/yard.git
fatal: remote error: access denied or repository not exported: /srv/git/daemon/yard.git
```

`attic.git` is served too, because `--export-all` covers everything under the base path. The second request is the one to learn from: asking for `/srv/git/daemon/yard.git` makes the daemon look for `/srv/git/daemon/srv/git/daemon/yard.git`, which is not there. Clients of a daemon with a base path use short paths, and the directory layout on the server stays the server's business. [[protocols-and-negotiation]] covers what the two sides then say to each other.

## Nothing to push to

The clone is an ordinary repository with an ordinary remote, so a push is an ordinary thing to try.

```console runnable
$ git -C mine config set user.name "Day Baker"

$ git -C mine config set user.email day@example.com

$ printf "Compost goes out on Thursday.\n" >> mine/yard.md

$ git -C mine commit -q -a -m "Note the compost day"

$ git -C mine push
fatal: remote error: access denied or repository not exported: /yard.git
```

The commit is made; only the push is refused. The daemon runs two services, `upload-pack` for readers and `receive-pack` for writers, and `receive-pack` is disabled. `--enable=receive-pack` would turn it on, and it would mean exactly what it sounds like: anybody who can reach the port may push anything, under any name, with no way to tell who did. Nobody runs that on purpose on a network they do not control. A repository that takes pushes takes them over SSH, where there is an account to blame, and the rules live in hooks — see [[hooks-and-policy]].

## A refusal that tells you nothing

The daemon's default answer to anything it will not serve is deliberately uninformative.

```console runnable
$ git ls-remote git://127.0.0.1/nope.git
fatal: remote error: access denied or repository not exported: /nope.git
```

There is no `nope.git` anywhere, and the message is the same one an existing-but-unexported repository gets: *access denied or repository not exported*. That is on purpose. An unauthenticated stranger probing names should not be able to learn which repositories exist on the server by the difference in the error. `--informative-errors` trades that away for a server you can debug, and the section after next shows both messages side by side.

## Stopping it, and the port that stays busy

The pid file is there to be used.

```console runnable
$ kill $(cat daemon.pid)

$ ss -ltn sport = :9418
State Recv-Q Send-Q Local Address:Port Peer Address:Port

$ git ls-remote git://127.0.0.1/yard.git
fatal: unable to connect to 127.0.0.1:
127.0.0.1[0: 127.0.0.1]: errno=Connection refused


$ git daemon --pid-file=daemon.pid --listen=127.0.0.1 --base-path=/srv/git/daemon --export-all > daemon.log 2>&1 &

$ cat daemon.log
[963697] Could not bind to 127.0.0.1: Address already in use
[963697] unable to allocate any listen sockets for host 127.0.0.1 on port 9418
fatal: unable to allocate any listen sockets on port 9418

$ ss -tn state time-wait sport = :9418
Recv-Q Send-Q Local Address:Port Peer Address:Port 
0      0          127.0.0.1:9418    127.0.0.1:48020
0      0          127.0.0.1:9418    127.0.0.1:48000
0      0          127.0.0.1:9418    127.0.0.1:48008

$ git daemon --detach --reuseaddr --pid-file=daemon.pid --listen=127.0.0.1 --port=9419 --base-path=/srv/git/daemon --export-all

$ git ls-remote git://127.0.0.1:9419/yard.git | head -2
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	HEAD
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main

$ git ls-remote git://127.0.0.1:9419/nope.git
fatal: remote error: access denied or repository not exported: /nope.git

$ kill $(cat daemon.pid)

$ git daemon --detach --reuseaddr --pid-file=daemon.pid --listen=127.0.0.1 --port=9419 --base-path=/srv/git/daemon --export-all

$ ss -ltn sport = :9419
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      5          127.0.0.1:9419      0.0.0.0:*   

$ ss -tn state time-wait sport = :9419
Recv-Q Send-Q Local Address:Port Peer Address:Port 
0      0          127.0.0.1:9419    127.0.0.1:35926

$ kill $(cat daemon.pid)
```

Four things happened there, and the middle two are the ones that catch people out.

The `kill` ends the daemon, the listening socket disappears, and a client now gets `Connection refused` from the kernel — nothing is on the port to answer. Then the immediate restart fails, and the message is `Could not bind to 127.0.0.1: Address already in use` even though `ss -ltn` just showed nothing listening. The explanation is in the next command: closed connections leave sockets in `TIME-WAIT` for about a minute, and they still hold the address. A daemon that cannot bind exits at once, and a `--detach`ed one does it silently, which is why that start was run in the foreground with its output in a file — a daemon that will not start is the one time you want its messages.

Three ways out: wait the minute, use another port, or start the daemon with `--reuseaddr` in the first place. `--port=9419` is the second, and the last command proves the third — a daemon started with `--reuseaddr` can be stopped and started again on the same port immediately, with a `TIME-WAIT` socket still sitting on the address. The kernel allows the second bind only when both the old socket and the new one were asking for the reuse, which is why passing the flag to the restart alone does not rescue a daemon that was first started without it. Every long-lived service passes `--reuseaddr`; the first start in this lesson left it out so that the failure had somewhere to happen.

## Which repositories are exported

`--export-all` is the blunt instrument. The default is one marker file per repository.

```console runnable
$ git daemon --detach --reuseaddr --pid-file=daemon.pid --listen=127.0.0.1 --port=9419 --base-path=/srv/git/daemon --informative-errors

$ ss -ltn sport = :9419
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      5          127.0.0.1:9419      0.0.0.0:*   

$ git ls-remote git://127.0.0.1:9419/yard.git
fatal: remote error: repository not exported: /yard.git

$ git ls-remote git://127.0.0.1:9419/nope.git
fatal: remote error: no such repository: /nope.git

$ touch /srv/git/daemon/yard.git/git-daemon-export-ok

$ git ls-remote git://127.0.0.1:9419/yard.git | head -2
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	HEAD
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main

$ git ls-remote git://127.0.0.1:9419/attic.git
fatal: remote error: repository not exported: /attic.git

$ kill $(cat daemon.pid)
```

This daemon has no `--export-all`, so `yard.git` is refused even though it is right there under the base path, and `--informative-errors` now says which of the two reasons it was: *repository not exported* for the one that exists, *no such repository* for the one that does not. An empty file called `git-daemon-export-ok` inside the bare repository is the whole mechanism; `touch` it and the next request is served. `attic.git` has no marker and stays refused, which is how a server with fifty repositories publishes three of them.

## The daemon's own log

Run the daemon in the foreground and its log goes to standard error, which a shell can put in a file.

```console runnable
$ git daemon --reuseaddr --pid-file=daemon.pid --listen=127.0.0.1 --port=9419 --base-path=/srv/git/daemon --export-all --informative-errors --verbose > daemon.log 2>&1 &

$ git ls-remote git://127.0.0.1:9419/yard.git | head -2
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	HEAD
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main

$ git ls-remote git://127.0.0.1:9419/nope.git
fatal: remote error: no such repository: /nope.git

$ kill $(cat daemon.pid)

$ cat daemon.log
[963747] Ready to rumble
[963750] Connection from 127.0.0.1:35982
[963750] Extended attribute "host": 127.0.0.1:9419
[963750] Extended attribute "protocol": version=2
[963750] Request upload-pack for '/yard.git'
[963747] [963750] Disconnected
[963753] Connection from 127.0.0.1:35990
[963753] Extended attribute "host": 127.0.0.1:9419
[963753] Extended attribute "protocol": version=2
[963753] Request upload-pack for '/nope.git'
[963753] '/srv/git/daemon/nope.git' does not appear to be a git repository
[963747] [963753] Disconnected (with error)
error: git-daemon died of signal 15
```

`> daemon.log 2>&1 &` sends both output streams to the file and puts the daemon in the background of this shell — your shell also prints a job number and the pid when it starts, which this capture has no terminal to show. `--verbose` makes it log every connection.

The log is readable from top to bottom: `Ready to rumble` is the daemon announcing that it is listening, then each connection gets a line with the client's address and port, the extended attributes the client sent — the `host` it believes it is talking to and the protocol version it wants — and the service it asked for, `upload-pack for '/yard.git'`. A clean finish logs `Disconnected`, a refusal logs the reason and then `Disconnected (with error)`. The last line is the `kill` arriving: signal 15 is `SIGTERM`, the polite stop.

That `host` attribute is the daemon's equivalent of a virtual host, and `--interpolated-path` can use it to serve a different directory per hostname. The reason lines are worth remembering: the client was told *no such repository*, while the log says `does not appear to be a git repository` and names the full path it tried.

## Naming the repositories exactly

A base path makes every repository under it addressable. `--strict-paths` goes the other way: you list the repositories, and the client must name them exactly.

```console runnable
$ git daemon --reuseaddr --pid-file=daemon.pid --listen=127.0.0.1 --port=9419 --export-all --informative-errors --verbose --strict-paths /srv/git/daemon/yard.git > daemon.log 2>&1 &

$ git ls-remote git://127.0.0.1:9419/srv/git/daemon/yard.git | head -2
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	HEAD
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main

$ git ls-remote git://127.0.0.1:9419/srv/git/daemon/attic.git
fatal: remote error: no such repository: /srv/git/daemon/attic.git

$ git ls-remote git://127.0.0.1:9419/yard.git
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.

$ kill $(cat daemon.pid)

$ cat daemon.log
[963760] Ready to rumble
[963764] Connection from 127.0.0.1:36004
[963764] Extended attribute "host": 127.0.0.1:9419
[963764] Extended attribute "protocol": version=2
[963764] Request upload-pack for '/srv/git/daemon/yard.git'
[963760] [963764] Disconnected
[963768] Connection from 127.0.0.1:36020
[963768] Extended attribute "host": 127.0.0.1:9419
[963768] Extended attribute "protocol": version=2
[963768] Request upload-pack for '/srv/git/daemon/attic.git'
[963768] '/srv/git/daemon/attic.git': not in directory list
[963760] [963768] Disconnected (with error)
[963770] Connection from 127.0.0.1:36036
[963770] Extended attribute "host": 127.0.0.1:9419
[963770] Extended attribute "protocol": version=2
[963770] Request upload-pack for '/yard.git'
fatal: detected dubious ownership in repository at '/yard.git'
To add an exception for this directory, call:

	git config --global --add safe.directory /yard.git
[963760] [963770] Disconnected (with error)
error: git-daemon died of signal 15
```

With `--strict-paths` and no base path, the URL carries the repository's real path on the server, and only the paths on the command line answer. `attic.git` is refused with *no such repository*, and the log says why in the daemon's own words: `not in directory list`. The short path fails differently, because without a base path there is nothing to prepend: the daemon takes `/yard.git` literally, finds nothing there, and the client gets the generic *Could not read from remote repository*. The log line underneath it — a complaint about ownership of a directory that does not exist — is Git's own repository check tripping over an absent path, and it is the kind of message that is only ever explained by the log next to it.

Combining `--strict-paths` with `--base-path` is possible and rarely what anybody means; the two answer the same question in opposite ways, so pick one.

## Where this leaves the service

Nothing is listening, nothing is left running, and the marker is gone.

```console runnable
$ ss -ltn sport = :9419
State Recv-Q Send-Q Local Address:Port Peer Address:Port

$ ps -o pid,comm -C git-daemon
    PID COMMAND

$ rm -f daemon.pid daemon.log /srv/git/daemon/yard.git/git-daemon-export-ok

$ git -C mine log -1 --format="%s"
Note the compost day

$ ls -A
mine
```

`ps -o pid,comm -C git-daemon` prints its heading and exits 1 when no process matches, which is the answer we wanted. The clone is still there with its local commit, and the remote it points at is now a URL that nothing answers — a reminder that the Git protocol's whole access model is whether the daemon is up and what it was told to export.

```quiz
id: daemon-who-may-read
question: "Who may read a repository served by `git daemon --export-all`?"
options:
  - text: "Anybody who can reach the port: the Git protocol has no authentication at all"
    correct: true
  - "Anybody with an account on the server, checked against /etc/passwd"
  - "Anybody whose public key is in the daemon user's authorized_keys"
  - "Only clients on the same machine, unless --listen is given"
explain: "There is no name, key or password in the protocol. What limits reach is the address the daemon binds, the firewall in front of it, and what it was told to export."
```

```quiz
id: daemon-export-marker
question: "A daemon runs with a base path and no `--export-all`. What makes one repository under that base path reachable?"
options:
  - text: "A file named git-daemon-export-ok inside that bare repository"
    correct: true
  - "A line naming it in /etc/gitconfig under [daemon]"
  - "Giving the daemon's account write permission on it"
  - "Setting receive.denyCurrentBranch in the repository"
explain: "The file's contents do not matter; its presence does. Removing it takes the repository out of service without restarting the daemon."
```

```quiz
id: daemon-why-read-only
question: "A push to a `git://` URL is refused. What would `--enable=receive-pack` change?"
options:
  - text: "It would let anybody who can reach the port push anything, with nothing to say who did"
    correct: true
  - "It would prompt for the account's password before accepting the push"
  - "It would accept pushes only from clients on the loopback address"
  - "It would accept pushes but record the client's address in the reflog"
explain: "The protocol carries no identity, so an anonymous writer cannot be held to anything. Pushing belongs on a transport with an account behind it."
```

```quiz
id: daemon-address-in-use
question: "You stop the daemon, `ss -ltn` shows nothing on 9418, and starting it again says `Address already in use`. Why?"
options:
  - text: "Closed connections leave TIME-WAIT sockets holding that address for about a minute"
    correct: true
  - "The pid file still exists and the daemon refuses to overwrite it"
  - "A second daemon is running but bound to a different address"
  - "The port is below 1024 and the restart needs root"
explain: "Wait it out, use another port, or start the daemon with --reuseaddr so a restart can bind straight away."
```

```task
id: daemon-serve-the-yard
title: Put the yard on the wire
goal: |
  `/srv/git/daemon-serve` holds `yard.git` and `attic.git`, and nothing is serving them.

  Start a Git daemon that serves both of them, so that `git://127.0.0.1:9421/yard.git` can be cloned. It must listen on the loopback address and on port 9421 only, run detached, and leave its process id in `daemon.pid` in the lab folder.
hints:
  - 'The base path is the directory the URLs are relative to: /srv/git/daemon-serve.'
  - 'A port other than 9418 needs --port; the URL then carries the port too.'
  - 'Without --export-all the daemon serves nothing here, because no repository is marked.'
  - 'Pass --reuseaddr as well, so you can stop and start it again without waiting for the port.'
setup: |
  DAEMON_DIR=/home/learner/lab/hosting-and-transports/daemon-serve
  DAEMON_SHAPE=stopped
  @include shared/daemon-start.sh
checks:
  - name: It listens on the loopback address, on port 9421
    run: ss -ltn sport = :9421 | tail -n +2 | awk '{print $4}'
    expect: |
      127.0.0.1:9421
  - name: Both repositories can be cloned through the daemon
    run: cd /home/learner/lab/hosting-and-transports/daemon-serve && rm -rf probe1 probe2 && git clone -q git://127.0.0.1:9421/yard.git probe1 && git clone -q git://127.0.0.1:9421/attic.git probe2 && git -C probe1 log --format=%s -1 && git -C probe2 log --format=%s -1
    expect: |
      Note the gate hour
      Note where the old books are
  - name: The pid file names the running daemon
    run: ps -o comm= -p $(cat /home/learner/lab/hosting-and-transports/daemon-serve/daemon.pid)
    expect: |
      git-daemon
solution: |
  cd ~/lab/hosting-and-transports/daemon-serve
  git daemon --detach --reuseaddr --pid-file=daemon.pid --listen=127.0.0.1 --port=9421 \
    --base-path=/srv/git/daemon-serve --export-all
  ss -ltn sport = :9421
  git clone git://127.0.0.1:9421/yard.git mine
```

```task
id: daemon-export-just-one
title: Publish one repository, not both
goal: |
  A daemon is already running on port 9422 with `/srv/git/daemon-export` as its base path and informative errors turned on. It was started without `--export-all`, so it refuses everything.

  Make `yard.git` reachable through it and leave `attic.git` refused. Do not restart the daemon.
hints:
  - 'The daemon decides per repository, and it goes by a file inside the bare repository.'
  - 'The file is empty; only its name matters.'
  - 'Nothing needs restarting: the daemon checks when the request arrives.'
setup: |
  DAEMON_DIR=/home/learner/lab/hosting-and-transports/daemon-export
  DAEMON_SHAPE=noexport
  DAEMON_PORT=9422
  @include shared/daemon-start.sh
checks:
  - name: yard.git answers
    run: git ls-remote git://127.0.0.1:9422/yard.git | grep -c refs/heads/main
    expect: |
      1
  - name: The marker is what did it, and attic.git has none
    run: test -f /srv/git/daemon-export/yard.git/git-daemon-export-ok && git ls-remote git://127.0.0.1:9422/attic.git 2>&1 | tail -1
    expect: |
      fatal: remote error: repository not exported: /attic.git
solution: |
  cd ~/lab/hosting-and-transports/daemon-export
  touch /srv/git/daemon-export/yard.git/git-daemon-export-ok
  git ls-remote git://127.0.0.1:9422/yard.git
  git ls-remote git://127.0.0.1:9422/attic.git 2>&1 | tail -1
```

```task
id: daemon-keep-it-on-the-loopback
title: Bring the daemon back to the loopback address
goal: |
  The daemon serving `/srv/git/daemon-loopback` on port 9423 was started without `--listen`, so it answers on every address this machine has. Its process id is in `daemon.pid` in the lab folder.

  Restart it so that it listens on `127.0.0.1` and port 9423 only, still serving both repositories. Keep it detached, and keep the pid file up to date.
hints:
  - 'Stop the running one first; its pid is in daemon.pid.'
  - '--listen takes an address, and the restart needs the same --base-path and --export-all as before.'
  - 'Pass --reuseaddr so the restart does not have to wait for the old connections to time out.'
checks:
  - name: The listening socket is the loopback one
    run: ss -ltn sport = :9423 | tail -n +2 | awk '{print $4}'
    expect: |
      127.0.0.1:9423
  - name: It still serves the repositories, and only there
    run: ss -ltn sport = :9423 | tail -n +2 | awk '{print $4}' | grep -c '^127.0.0.1:9423$' && cd /home/learner/lab/hosting-and-transports/daemon-loopback && rm -rf probe && git clone -q git://127.0.0.1:9423/yard.git probe && git -C probe log --format=%s -1
    expect: |
      1
      Note the gate hour
setup: |
  DAEMON_DIR=/home/learner/lab/hosting-and-transports/daemon-loopback
  DAEMON_SHAPE=wideopen
  DAEMON_PORT=9423
  @include shared/daemon-start.sh
solution: |
  cd ~/lab/hosting-and-transports/daemon-loopback
  kill $(cat daemon.pid)
  git daemon --detach --reuseaddr --pid-file=daemon.pid --listen=127.0.0.1 --port=9423 \
    --base-path=/srv/git/daemon-loopback --export-all
  ss -ltn sport = :9423
```

```task
id: daemon-name-the-repositories
title: Serve one repository by its exact path
goal: |
  `/srv/git/daemon-strict` holds `yard.git` and `attic.git`, and nothing is serving them.

  Start a daemon on the loopback address and port 9424 that serves `yard.git` and only `yard.git`, named by its full path on the server, with informative errors turned on. A client must be able to clone `git://127.0.0.1:9424/srv/git/daemon-strict/yard.git`, and `attic.git` must come back as *no such repository*. Leave its process id in `daemon.pid` in the lab folder.
hints:
  - 'One option makes the daemon match paths exactly instead of prefixing a base path.'
  - 'The repositories it may serve are the arguments after the options, with their full paths.'
  - 'Do not pass --base-path: with it, the client path would be prefixed before the match.'
  - 'The repositories carry no marker files, so the daemon still needs --export-all.'
setup: |
  DAEMON_DIR=/home/learner/lab/hosting-and-transports/daemon-strict
  DAEMON_SHAPE=stopped
  @include shared/daemon-start.sh
checks:
  - name: The full path to yard.git answers
    run: git ls-remote git://127.0.0.1:9424/srv/git/daemon-strict/yard.git | grep -c refs/heads/main
    expect: |
      1
  - name: attic.git is not in the list
    run: git ls-remote git://127.0.0.1:9424/srv/git/daemon-strict/attic.git 2>&1 | tail -1
    expect: |
      fatal: remote error: no such repository: /srv/git/daemon-strict/attic.git
  - name: The daemon is detached, with its pid on file
    run: ps -o comm= -p $(cat /home/learner/lab/hosting-and-transports/daemon-strict/daemon.pid)
    expect: |
      git-daemon
solution: |
  cd ~/lab/hosting-and-transports/daemon-strict
  git daemon --detach --reuseaddr --pid-file=daemon.pid --listen=127.0.0.1 --port=9424 \
    --export-all --informative-errors --strict-paths /srv/git/daemon-strict/yard.git
  git ls-remote git://127.0.0.1:9424/srv/git/daemon-strict/yard.git
  git ls-remote git://127.0.0.1:9424/srv/git/daemon-strict/attic.git 2>&1 | tail -1
```
