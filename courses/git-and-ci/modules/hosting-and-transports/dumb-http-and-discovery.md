---
id: dumb-http-and-discovery
title: Dumb HTTP and repository discovery
summary: "The dumb protocol needs no Git on the server at all: a web server that hands out files is enough, as long as two listings beside the objects tell a client what is there. This lesson serves a bare repository with Python's own web server, watches a clone fetch one object per request, sees what a stale listing does to a fetch, enables the hook that keeps it current, and packs the repository so the whole history arrives in one file."
minutes: 50
objectives:
  - "Explain what makes a transport dumb and what the server has to be able to do"
  - "Write the two listings a dumb client reads with git update-server-info"
  - "Identify the requests a clone makes over dumb HTTP, loose and packed"
  - "Explain why a clone of a repository with no listing is reported as not found"
  - "Say what a stale info/refs does to a clone and to a fetch, and what refreshes it"
  - "Enable the post-update hook and name what it runs"
  - "Say why a push over dumb HTTP is refused and how such a server is fed instead"
sources:
  - title: "Pro Git, The Protocols"
    url: https://git-scm.com/book/en/v2/Git-Internals-Transfer-Protocols
  - title: "git-update-server-info(1)"
    url: https://git-scm.com/docs/git-update-server-info
  - title: "Git protocol, dumb HTTP transport"
    url: https://git-scm.com/docs/http-protocol#_dumb_clients
resources:
  - title: "githooks(5), post-update"
    url: https://git-scm.com/docs/githooks#post-update
    kind: reference
    note: "The hook every bare repository ships a sample of, written for exactly this job."
  - title: "git-config(1), repack.updateServerInfo"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-repackupdateServerInfo
    kind: reference
    note: "Why a repack keeps the pack listing right without being asked."
---

## The protocol with no server

Every transport so far has had a program on the other end: `git-upload-pack` over SSH, `git daemon` on its own port, `git-http-backend` behind a web server. The dumb protocol has none. The other end is a web server handing out files, and the client does all the work — it reads a file to find out which commits exist, then asks for objects by their paths and walks the history itself, one request at a time.

That is what *dumb* means here. It is not an insult to the server; it is a description of how little it has to know. Any static web server will do, and so will a file share, a CD-ROM or an S3 bucket. Nothing on the server has to be able to run Git, and nothing has to be installed. The price is paid by the client, which cannot ask a question and so has to fetch and read everything it might need, and by whoever maintains the server, who has to keep two small listings up to date or the whole thing stops working.

Nobody should choose this for a service people use. It is here because it still works, because old hosts and archive mirrors still run it, and because it shows the repository format doing the job of a protocol — which is exactly what makes a Git repository a thing you can copy with any tool that copies directories.

## What is on the machine

```console runnable
$ pwd
/home/learner/lab/hosting-and-transports/dumb

$ ls /srv/git/dumb
attic.git
yard.git

$ ls -A /srv/git/dumb/yard.git
HEAD
config
description
hooks
info
objects
refs

$ ls -A /srv/git/dumb/yard.git/info
exclude

$ find /srv/git/dumb/yard.git/objects -type f -path '*/??/*' | wc -l
10

$ ss -ltn sport = :8085
State Recv-Q Send-Q Local Address:Port Peer Address:Port
```

Two bare repositories in a folder, each with the layout of any Git repository: `HEAD`, `config`, `refs`, `objects`. Ten files under `objects` in a two-letter directory, each one a loose object — three commits, three trees, three blobs and the tag object for `v1`.

What is missing is in `info`: the only file there is `exclude`, the one every repository has. There is no `info/refs`, and no web server. Both are this lesson's work.

## A web server in one command

Python ships a web server for exactly this sort of job, and it is enough:

```console runnable
$ python3 -m http.server 8085 --bind 127.0.0.1 --directory /srv/git/dumb > dumb.log 2>&1 &

$ ss -ltn sport = :8085
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      5          127.0.0.1:8085      0.0.0.0:*   

$ curl -sS -o /dev/null -w '%{http_code} %{content_type}\n' 'http://127.0.0.1:8085/yard.git/info/refs?service=git-upload-pack'
404 text/html;charset=utf-8
```

`python3 -m http.server` serves a directory over HTTP and logs a line per request, which is why it stands in here for Apache or nginx. `--bind 127.0.0.1` keeps it on the loopback address, `--directory` names what it serves, and the port is the first argument. The log goes to a file in the lab folder, and the program goes into the background, so the terminal comes back.

The last command asks for the URL a smart client tries first — the one from the previous lesson — and gets a 404 and an HTML error page. There is no `git-http-backend` here to answer it, and no file of that name either. A smart client cannot work with this server at all.

## A clone with nothing to discover

```console runnable
$ git clone http://127.0.0.1:8085/yard.git mine
Cloning into 'mine'...
fatal: repository 'http://127.0.0.1:8085/yard.git/' not found

$ sed -nE 's/.*] //p' dumb.log
code 404, message File not found
"GET /yard.git/info/refs?service=git-upload-pack HTTP/1.1" 404 -
code 404, message File not found
"GET /yard.git/info/refs?service=git-upload-pack HTTP/1.1" 404 -
```

`fatal: repository not found` is the message, and the log says why: Git asked for the service URL twice, and twice it was not there. The `code 404` lines are the server saying it looked for a file and did not find one; the lines in quotes are the requests themselves, with the timestamps trimmed off the front so the output is the same every run.

What Git does *not* do is try `objects/` on its own. A client that gets a 404 for the service URL falls back to the dumb protocol, and the first thing the dumb protocol asks for is `info/refs` — a plain file, with no query string. That is missing too, so there is nothing to clone and Git stops. The repository is right there on disk, complete; what is missing is the listing that says so.

## The listing a dumb client reads

```console runnable
$ git -C /srv/git/dumb/yard.git update-server-info

$ ls -A /srv/git/dumb/yard.git/info
exclude
refs

$ cat /srv/git/dumb/yard.git/info/refs
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main
edb3f1f82707a156392f5c639380d31693f35cfd	refs/tags/v1
aeb0449fb740e20ba15bd1254d4b85486a1bc5a5	refs/tags/v1^{}

$ cat /srv/git/dumb/yard.git/objects/info/packs


$ curl -sS -o /dev/null -w '%{http_code} %{content_type} %{size_download}\n' 'http://127.0.0.1:8085/yard.git/info/refs?service=git-upload-pack'
200 application/octet-stream 168

$ curl -sS 'http://127.0.0.1:8085/yard.git/info/refs'
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main
edb3f1f82707a156392f5c639380d31693f35cfd	refs/tags/v1
aeb0449fb740e20ba15bd1254d4b85486a1bc5a5	refs/tags/v1^{}
```

`git update-server-info` writes that listing. It is one line per ref: the object's full hash, a tab, and the ref's name. An annotated tag gets a second line with `^{}` after the name, carrying the commit the tag points at, so that a client can resolve the tag without downloading the tag object first.

The second file, `objects/info/packs`, lists the packfiles. There are none yet — all ten objects are loose — so the file exists and is empty. Both files are written by that one command, and both are plain files under the document root. Nothing generates them on request; they are as current as the last time somebody ran it.

Now the service URL answers 200, and the content type is the whole story: `application/octet-stream` is what a web server says about a file it cannot name, and it is not `application/x-git-upload-pack-advertisement`. Git looks at that header, sees that nothing on the other end spoke the smart protocol, and falls back. The last command fetches the same URL without the query string and gets the same bytes, because the query string was never for the server — it was for the program the server does not have.

## Cloning object by object

```console runnable
$ N=$(wc -l < dumb.log)

$ git clone http://127.0.0.1:8085/yard.git mine
Cloning into 'mine'...

$ git -C mine log --format="%s"
Note the gate hour
Add the oven list
Start the yard book

$ git -C mine tag
v1

$ tail -n +$((N+1)) dumb.log | sed -nE 's/.*] //p'
"GET /yard.git/info/refs?service=git-upload-pack HTTP/1.1" 200 -
"GET /yard.git/HEAD HTTP/1.1" 200 -
"GET /yard.git/objects/e7/09e20dbeb50d520057bed8fe01bc6bf329bdbd HTTP/1.1" 200 -
"GET /yard.git/objects/ed/b3f1f82707a156392f5c639380d31693f35cfd HTTP/1.1" 200 -
"GET /yard.git/objects/95/165a07241e364175010361fb140305f2be1c10 HTTP/1.1" 200 -
"GET /yard.git/objects/ae/b0449fb740e20ba15bd1254d4b85486a1bc5a5 HTTP/1.1" 200 -
"GET /yard.git/objects/a9/33bd8988a22dd64b2fa2b7ad81e76ae86aba6a HTTP/1.1" 200 -
"GET /yard.git/objects/7d/31ba7b4cb1ed1ef6f4039998c8c518c69f67ac HTTP/1.1" 200 -
"GET /yard.git/objects/34/1920d72e9e1ea3d81eab8956ace8100e201cb9 HTTP/1.1" 200 -
"GET /yard.git/objects/2f/5f3fbb3dc7af123b48fef58244b4b457f26f34 HTTP/1.1" 200 -
"GET /yard.git/objects/a7/3183460a2c58182234890e77c181ef946c474f HTTP/1.1" 200 -
"GET /yard.git/objects/a4/ac052a2457fcd89be57a0a7bd905a1ddda9aca HTTP/1.1" 200 -
```

Twelve requests for a three-commit repository. The first two are discovery: `info/refs` for the refs, then `HEAD` to find out which branch to check out — a plain file holding `ref: refs/heads/main`. After that it is one GET per object, at the path the object lives at on disk: `objects/` plus the first two characters of its hash, a slash, and the other thirty-eight.

Read the order and you can watch the client walk the history. It asks for the tip commit, then the tag object, then a tree, then the commits and trees and blobs behind them. Each answer tells it what to ask for next, because a commit names its tree and its parent and a tree names its entries. A smart server would have sent one packfile after one round of negotiation; here the client discovers the shape of the history by reading it, which is why the number of requests grows with the size of the history rather than with the size of the fetch. [[protocols-and-negotiation]] has the conversation a smart client has instead.

The clone is a normal clone. It has the three commits, the tag, and a remote it can fetch from.

## Asking only for the refs

```console runnable
$ N=$(wc -l < dumb.log)

$ git ls-remote http://127.0.0.1:8085/yard.git
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	HEAD
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main
edb3f1f82707a156392f5c639380d31693f35cfd	refs/tags/v1
aeb0449fb740e20ba15bd1254d4b85486a1bc5a5	refs/tags/v1^{}

$ tail -n +$((N+1)) dumb.log | sed -nE 's/.*] //p'
"GET /yard.git/info/refs?service=git-upload-pack HTTP/1.1" 200 -
"GET /yard.git/HEAD HTTP/1.1" 200 -
```

Two requests, and the answer is the listing plus one line for `HEAD`. `git ls-remote` over a dumb server is cheap because the listing is a file: the server reads it off disk and sends it, and no process starts anywhere. The `HEAD` line comes from the `HEAD` file, resolved against the refs it just read.

This is the one thing dumb HTTP is genuinely good at. A mirror that is only ever polled — *has the tip moved?* — costs the server two file reads.

## Nothing to push into

The clone is a clone, so it can be worked in. Here is a commit in it, and the obvious thing to do with one:

```console runnable
$ git -C mine config set user.name "Day Baker"

$ git -C mine config set user.email day@example.com

$ printf "Compost goes out on Thursday.\n" >> mine/yard.md

$ git -C mine commit -q -a -m "Note the compost day"

$ git -C mine push
error: Cannot access URL http://127.0.0.1:8085/yard.git/, return code 22
fatal: git-http-push failed
error: failed to push some refs to 'http://127.0.0.1:8085/yard.git'
```

A clone made over HTTP has that URL as its `origin`, so `git push` tries it, and `git-http-push` is the program Git uses for that: it is a WebDAV client, and it expects the server to accept `PROPFIND`, `MKCOL`, `PUT` and `MOVE` requests so it can write objects and refs as files. Python's web server answers none of them, so the attempt stops at the first one with curl's `return code 22` — an HTTP response the client calls an error.

Almost nothing serves WebDAV any more, and nothing should: a client writing objects and refs into a repository as files cannot be told no, cannot be made atomic, and leaves no reflog. Treat a dumb server as read-only. The repositories behind one are fed another way — over the filesystem, over SSH, or by whatever process builds the mirror.

## A listing that has gone stale

Here is that other way, and the trap that comes with it. The clone gets a commit, and it goes into the served repository over the filesystem:

```console runnable
$ git -C mine push /srv/git/dumb/yard.git main
To /srv/git/dumb/yard.git
   e709e20..57f799b  main -> main

$ git -C /srv/git/dumb/yard.git log --format="%s" -1 main
Note the compost day

$ head -1 /srv/git/dumb/yard.git/info/refs
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main

$ git clone -q http://127.0.0.1:8085/yard.git other

$ git -C other log --format="%s" -1
Note the gate hour

$ git -C other fetch

$ git -C /srv/git/dumb/yard.git update-server-info

$ git -C other fetch
From http://127.0.0.1:8085/yard
   e709e20..57f799b  main       -> origin/main

$ git -C other log --format="%s" -1 origin/main
Note the compost day
```

The push worked: the repository's `main` is the new commit, and its objects are all there. The listing still names the commit before it, because nothing told it otherwise — `git push` updates refs, and `info/refs` is not a ref. It is a copy of the refs, made once.

So a fresh clone gets the old commit and says nothing about it. A `fetch` in that clone reads the same listing, sees the ref where it already is, and reports nothing to do. Neither client is broken and neither is lied to exactly; they are reading a file that is out of date, and from the outside there is no way to tell. One `git update-server-info` on the server fixes both, and the same `fetch`, run again, moves `origin/main` to the commit that was there all along.

A stale `info/refs` is the classic dumb-server fault, and it looks like nothing: no error, no warning, just a mirror that quietly stopped moving.

## The hook that refreshes it

```console runnable
$ cat /srv/git/dumb/yard.git/hooks/post-update.sample
#!/bin/sh
#
# An example hook script to prepare a packed repository for use over
# dumb transports.
#
# To enable this hook, rename this file to "post-update".

exec git update-server-info

$ cp /srv/git/dumb/yard.git/hooks/post-update.sample /srv/git/dumb/yard.git/hooks/post-update

$ chmod +x /srv/git/dumb/yard.git/hooks/post-update

$ printf "Rye bread on Mondays.\n" >> mine/oven.md

$ git -C mine commit -q -a -m "Note the rye day"

$ git -C mine push /srv/git/dumb/yard.git main
To /srv/git/dumb/yard.git
   57f799b..0bca615  main -> main

$ head -1 /srv/git/dumb/yard.git/info/refs
0bca615c9cd9b9954e75be3753a8d57e8831fe22	refs/heads/main

$ git -C /srv/git/dumb/yard.git log --format="%H %s" -1 main
0bca615c9cd9b9954e75be3753a8d57e8831fe22 Note the rye day
```

Every repository ships a sample hook for this, and the comment at the top says what it is for. Rename it — or copy it, as here — make it executable, and `git update-server-info` runs after every push. The next push proves it: the listing moves on its own, with nothing run by hand.

`post-update` is the right hook for the job because it runs once, after all the refs have been updated, and its output goes to the pusher. It is the only hook Git ships enabled-by-example in this way, which says something about how often people have been bitten. [[hooks-and-policy]] covers the rest of them, and when each one runs.

## Packs, and the second listing

Ten loose objects was fine. Sixteen is already a clone with sixteen requests in it, and a real repository has hundreds of thousands:

```console runnable
$ find /srv/git/dumb/yard.git/objects -type f -path '*/??/*' | wc -l
16

$ git -C /srv/git/dumb/yard.git repack -adn

$ find /srv/git/dumb/yard.git/objects -type f -path '*/??/*' | wc -l
0

$ ls /srv/git/dumb/yard.git/objects/pack
pack-0a5aa6f199fb62bb907cc631e54f7c0e491530c6.bitmap
pack-0a5aa6f199fb62bb907cc631e54f7c0e491530c6.idx
pack-0a5aa6f199fb62bb907cc631e54f7c0e491530c6.pack
pack-0a5aa6f199fb62bb907cc631e54f7c0e491530c6.rev

$ cat /srv/git/dumb/yard.git/objects/info/packs


$ N=$(wc -l < dumb.log)

$ git clone http://127.0.0.1:8085/yard.git try
Cloning into 'try'...
error: Unable to find 0bca615c9cd9b9954e75be3753a8d57e8831fe22 under http://127.0.0.1:8085/yard.git
Cannot obtain needed object 0bca615c9cd9b9954e75be3753a8d57e8831fe22
error: fetch failed.

$ tail -n +$((N+1)) dumb.log | sed -nE 's/.*] //p'
"GET /yard.git/info/refs?service=git-upload-pack HTTP/1.1" 200 -
"GET /yard.git/HEAD HTTP/1.1" 200 -
code 404, message File not found
"GET /yard.git/objects/0b/ca615c9cd9b9954e75be3753a8d57e8831fe22 HTTP/1.1" 404 -
code 404, message File not found
"GET /yard.git/objects/ed/b3f1f82707a156392f5c639380d31693f35cfd HTTP/1.1" 404 -
code 404, message File not found
"GET /yard.git/objects/info/http-alternates HTTP/1.1" 404 -
code 404, message File not found
"GET /yard.git/objects/info/alternates HTTP/1.1" 404 -
"GET /yard.git/objects/info/packs HTTP/1.1" 200 -

$ git -C /srv/git/dumb/yard.git repack -ad

$ cat /srv/git/dumb/yard.git/objects/info/packs
P pack-0a5aa6f199fb62bb907cc631e54f7c0e491530c6.pack


$ N=$(wc -l < dumb.log)

$ rm -rf try && git clone -q http://127.0.0.1:8085/yard.git try

$ git -C try log --format="%s" -1
Note the rye day

$ tail -n +$((N+1)) dumb.log | sed -nE 's/.*] //p'
"GET /yard.git/info/refs?service=git-upload-pack HTTP/1.1" 200 -
"GET /yard.git/HEAD HTTP/1.1" 200 -
code 404, message File not found
"GET /yard.git/objects/0b/ca615c9cd9b9954e75be3753a8d57e8831fe22 HTTP/1.1" 404 -
code 404, message File not found
"GET /yard.git/objects/ed/b3f1f82707a156392f5c639380d31693f35cfd HTTP/1.1" 404 -
code 404, message File not found
"GET /yard.git/objects/info/http-alternates HTTP/1.1" 404 -
code 404, message File not found
"GET /yard.git/objects/info/alternates HTTP/1.1" 404 -
"GET /yard.git/objects/info/packs HTTP/1.1" 200 -
"GET /yard.git/objects/pack/pack-0a5aa6f199fb62bb907cc631e54f7c0e491530c6.idx HTTP/1.1" 200 -
"GET /yard.git/objects/pack/pack-0a5aa6f199fb62bb907cc631e54f7c0e491530c6.pack HTTP/1.1" 200 -
```

`git repack -ad` rewrites the loose objects into one packfile: `-a` puts everything in one pack and `-d` removes what is then redundant, loose objects included. The `-n` on the first run is the interesting part — it tells the repack *not* to refresh the server info — and that leaves the repository in the one state a dumb client cannot read. The objects are no longer where the listing says they are, and the listing of packs is still empty.

The failure is worth reading twice. The client asks for the tip commit by path and gets a 404; it asks for the tag object and gets a 404; it tries `objects/info/http-alternates` and `objects/info/alternates`, in case the objects live in another repository; and then it reads `objects/info/packs`, which is empty, and gives up with `Cannot obtain needed object`. It had nowhere left to look.

The second repack, without `-n`, refreshes the listing itself — `repack.updateServerInfo` defaults to true, and that is what `-n` turns off. Now the pack is listed, and the same clone works: the client tries the loose paths, 404s, reads the listing, downloads the pack's index and then the pack itself, and has the whole history in two requests. The name of the pack is its own checksum, so it changes whenever the pack is rebuilt — which is why the listing has to be rewritten with it, and why a repack that skips that step breaks the server. [[packs-and-performance]] is about what is inside that file.

Note what a dumb client *cannot* do here: ask for part of the pack. It takes the whole thing, however much of it it already has. For a first clone that is a good trade; for a daily fetch of one commit it is a terrible one, and it is the reason a dumb mirror of a large repository is painful to keep up to date.

## Everything under the root is readable

```console runnable
$ curl -sS 'http://127.0.0.1:8085/yard.git/config'
[core]
	repositoryformatversion = 0
	filemode = true
	bare = true

$ curl -sS 'http://127.0.0.1:8085/' | grep -o 'href="[^"]*"'
href="attic.git/"
href="yard.git/"
```

A dumb server has no idea which files are Git's business. It serves `config`, it serves `description`, it serves the hooks directory, and here it serves a directory listing of the repositories too, because Python's server generates one for a folder with no `index.html`. That is how a client discovers a second repository, and it is also the whole of the access control: everything under the document root is readable by everybody who can reach it.

Two consequences worth remembering. A served `config` is readable, so nothing private may go in it — no URLs with credentials in them, no notes about internal hosts. And a `.git` directory left under a web root — the one inside a working tree, deployed by copying the project onto the server — is a complete repository that anybody can clone, with every commit ever made. Hosting providers block the name for that reason; the better fix is not to put it there.

## Where this leaves the service

```console runnable
$ pkill -x python3

$ ss -ltn sport = :8085
State Recv-Q Send-Q Local Address:Port Peer Address:Port

$ git -C mine log --format="%s" -3
Note the rye day
Note the compost day
Note the gate hour

$ ls -A
dumb.log
mine
other
try
```

The server is stopped, the port is free, and the clone keeps the three commits it collected. Everything the service needed lived in two files that any program can write, which is the point: a Git repository is a directory, and a protocol that only copies directories is enough to read one.

What you give up is everything the smart protocols do — negotiation, one packfile, writing. [[maintenance-and-integrity]] has the housekeeping that keeps a served repository small, and the next lesson puts a real front end on one.

```quiz
id: dumb-what-server
question: "What does a server need to be able to do to serve the dumb HTTP protocol?"
options:
  - text: "Hand out files under a document root; it needs no Git and runs no program for the client"
    correct: true
  - "Run git-http-backend as a CGI program and set GIT_PROJECT_ROOT"
  - "Run git daemon on port 9418 and allow the upload-pack service"
  - "Accept WebDAV requests, since that is how a dumb client reads a repository"
explain: "Dumb means the server only serves files. WebDAV is for the push direction, which almost nothing offers."
```

```quiz
id: dumb-two-listings
question: "Which files does `git update-server-info` write, and why does a dumb client need them?"
options:
  - text: "info/refs, because the client cannot ask which refs exist, and objects/info/packs, because it cannot list the packs directory"
    correct: true
  - "info/refs only; the packs are discovered from the directory listing the web server generates"
  - "HEAD and info/refs, because a dumb client cannot read HEAD directly"
  - "A packfile and its index, so that the client gets the history in one request"
explain: "A web server offers no way to enumerate anything, so both listings have to exist as files. HEAD is already a file and is read as one."
```

```quiz
id: dumb-stale-refs
question: "A commit is pushed into a repository served over dumb HTTP, and nothing refreshes `info/refs`. What does a client see?"
options:
  - text: "The commit before it, with no error: a clone checks out the old tip and a fetch reports nothing to do"
    correct: true
  - "A warning that the listing is out of date, and then the new commit"
  - "A fatal error, because the objects in the repository no longer match the listing"
  - "The new commit, because a fetch reads the refs directory when the listing is older than it"
explain: "The listing is a copy of the refs, not a view of them. A client that reads an old copy is simply told less, silently."
```

```quiz
id: dumb-post-update
question: "What is the `post-update` hook sample in every bare repository for?"
options:
  - text: "Running git update-server-info after a push, so a repository served over a dumb transport stays readable"
    correct: true
  - "Rejecting pushes that would break a dumb client"
  - "Repacking the repository after every push, which is what keeps the pack listing right"
  - "Notifying a mirror that it should fetch, which is how dumb servers are kept in step"
explain: "The sample is two lines of comment and `exec git update-server-info`. Repacking refreshes the listing too, but that is not what the hook does."
```

```task
id: dumb-serve-the-yard
title: Put the yard on a static web server
goal: |
  `/srv/git/dumb-serve` holds `yard.git` and `attic.git`, nothing is listening, and neither repository has ever had `git update-server-info` run in it.

  Serve that folder over HTTP on port 8086 of the loopback address, with the server's output in `dumb.log` in the lab folder, and make both repositories clonable over it.
hints:
  - 'python3 -m http.server takes the port, --bind and --directory.'
  - 'Send both streams to the log and put the server in the background: > dumb.log 2>&1 &.'
  - 'A dumb client reads info/refs, and one command per repository writes it.'
setup: |
  DUMB_DIR=/home/learner/lab/hosting-and-transports/dumb-serve
  DUMB_SHAPE=stopped
  DUMB_PORT=8086
  @include shared/dumb-start.sh
checks:
  - name: It serves the folder on the loopback address, on port 8086
    run: ss -ltn sport = :8086 | tail -n +2 | awk '{print $4}'
    expect: |
      127.0.0.1:8086
  - name: Both repositories can be cloned over HTTP
    run: cd /home/learner/lab/hosting-and-transports/dumb-serve && rm -rf probe1 probe2 && git clone -q http://127.0.0.1:8086/yard.git probe1 && git clone -q http://127.0.0.1:8086/attic.git probe2 && git -C probe1 log --format=%s -1 && git -C probe2 log --format=%s -1
    expect: |
      Note the gate hour
      Note where the old books are
  - name: The server's log is in the lab folder
    run: 'grep -c -m1 "GET /yard.git/info/refs" /home/learner/lab/hosting-and-transports/dumb-serve/dumb.log'
    expect: |
      1
solution: |
  cd ~/lab/hosting-and-transports/dumb-serve
  python3 -m http.server 8086 --bind 127.0.0.1 --directory /srv/git/dumb-serve > dumb.log 2>&1 &
  until ss -ltn "sport = :8086" | tail -n +2 | grep -q .; do :; done
  git -C /srv/git/dumb-serve/yard.git update-server-info
  git -C /srv/git/dumb-serve/attic.git update-server-info
  git clone http://127.0.0.1:8086/yard.git mine
```

```task
id: dumb-refresh-the-listing
title: Catch up a listing that fell behind
goal: |
  `/srv/git/dumb-stale/yard.git` is served on port 8087 and holds a commit called `Note the compost day`, but a clone made over HTTP checks out `Note the gate hour` instead.

  Make a clone over `http://127.0.0.1:8087/yard.git` arrive at `Note the compost day`, without restarting the server and without touching the clone you make.
hints:
  - 'Compare `git -C /srv/git/dumb-stale/yard.git log -1 main` with the first line of info/refs in that repository.'
  - 'A push moves refs. It does not rewrite the copy of them a dumb client reads.'
  - 'One command in the served repository writes that copy again.'
setup: |
  DUMB_DIR=/home/learner/lab/hosting-and-transports/dumb-stale
  DUMB_SHAPE=stale
  DUMB_PORT=8087
  @include shared/dumb-start.sh
checks:
  - name: A clone over HTTP arrives at the newest commit
    run: cd /home/learner/lab/hosting-and-transports/dumb-stale && rm -rf probe && git clone -q http://127.0.0.1:8087/yard.git probe && git -C probe log --format=%s -1
    expect: |
      Note the compost day
  - name: The listing and the ref agree
    run: 'test "$(head -1 /srv/git/dumb-stale/yard.git/info/refs | cut -f1)" = "$(git -C /srv/git/dumb-stale/yard.git rev-parse main)" && echo agreed'
    expect: |
      agreed
solution: |
  git -C /srv/git/dumb-stale/yard.git update-server-info
  cd ~/lab/hosting-and-transports/dumb-stale
  git clone http://127.0.0.1:8087/yard.git mine
  git -C mine log --format="%s" -1
```

```task
id: dumb-keep-it-current
title: Make pushes keep the listing current
goal: |
  `/srv/git/dumb-hook/yard.git` is served on port 8088 and its listing is current. The lab folder holds `work`, a clone with one commit in it that has not been pushed; `work` has a second remote, `srv`, that writes straight to the served repository.

  Push that commit, and arrange that this push and every later one leaves the listing current without anybody running a command for it.
hints:
  - 'The repository already ships a sample of the hook that does this; look in its hooks folder.'
  - 'A sample is enabled by giving it the name without .sample, and making it executable.'
  - 'Enable the hook before you push, or the push it should have handled will not have been handled.'
setup: |
  DUMB_DIR=/home/learner/lab/hosting-and-transports/dumb-hook
  DUMB_SHAPE=pending
  DUMB_PORT=8088
  @include shared/dumb-start.sh
checks:
  - name: The commit is in the served repository
    run: git -C /srv/git/dumb-hook/yard.git log --format=%s main | grep -c '^Note the compost day$'
    expect: |
      1
  - name: The hook is in place and runs the right command
    run: test -x /srv/git/dumb-hook/yard.git/hooks/post-update && grep -c update-server-info /srv/git/dumb-hook/yard.git/hooks/post-update
    expect: |
      1
  - name: A later push refreshes the listing by itself
    run: 'cd /home/learner/lab/hosting-and-transports/dumb-hook && rm -rf audit && git clone -q /srv/git/dumb-hook/yard.git audit && git -C audit -c user.name=Checker -c user.email=checker@example.com commit -q --allow-empty -m "A later push" && git -C audit push -q origin main && test "$(head -1 /srv/git/dumb-hook/yard.git/info/refs | cut -f1)" = "$(git -C /srv/git/dumb-hook/yard.git rev-parse main)" && echo refreshed'
    expect: |
      refreshed
solution: |
  cd /srv/git/dumb-hook/yard.git/hooks
  cp post-update.sample post-update
  chmod +x post-update
  cd ~/lab/hosting-and-transports/dumb-hook/work
  git push srv main
  head -1 /srv/git/dumb-hook/yard.git/info/refs
```

```task
id: dumb-serve-one-pack
title: Serve the history as one file
goal: |
  `/srv/git/dumb-pack/yard.git` is served on port 8089 and holds its ten objects loose, so a clone over HTTP makes a request for every one of them.

  Pack that repository so that a clone collects the history from a single packfile instead, and leave it clonable.
hints:
  - 'git repack -a puts everything in one pack; -d removes what the new pack makes redundant.'
  - 'The listing of packs is a file too, and a repack writes it unless it is told not to.'
  - 'Count the loose objects with find /srv/git/dumb-pack/yard.git/objects -type f -path "*/??/*".'
setup: |
  DUMB_DIR=/home/learner/lab/hosting-and-transports/dumb-pack
  DUMB_SHAPE=informed
  DUMB_PORT=8089
  @include shared/dumb-start.sh
checks:
  - name: The objects are in one pack and none are loose
    run: find /srv/git/dumb-pack/yard.git/objects -type f -path '*/??/*' | wc -l && ls /srv/git/dumb-pack/yard.git/objects/pack/*.pack | wc -l
    expect: |
      0
      1
  - name: The listing names that pack, and a clone still works
    run: cd /home/learner/lab/hosting-and-transports/dumb-pack && grep -c '^P pack-.*\.pack$' /srv/git/dumb-pack/yard.git/objects/info/packs && rm -rf probe && git clone -q http://127.0.0.1:8089/yard.git probe && git -C probe log --format=%s -1
    expect: |
      1
      Note the gate hour
solution: |
  git -C /srv/git/dumb-pack/yard.git repack -ad
  cat /srv/git/dumb-pack/yard.git/objects/info/packs
  cd ~/lab/hosting-and-transports/dumb-pack
  git clone http://127.0.0.1:8089/yard.git mine
  git -C mine log --format="%s" -1
```
