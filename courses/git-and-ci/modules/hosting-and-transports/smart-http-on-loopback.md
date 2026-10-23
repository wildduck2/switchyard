---
id: smart-http-on-loopback
title: Smart HTTP
summary: "HTTP is the transport that gets through anything, and Git serves it with one CGI program, git-http-backend. This lesson runs that program behind a short web server of the lab's own, watches the two requests a clone makes, reads the pkt-lines of the advertisement, has a push refused for being anonymous and then accepted with a header, marks a repository as exportable, and turns the push switch on in both directions to see what each one means."
minutes: 55
objectives:
  - "Explain what git-http-backend is and what a web server has to give it"
  - "Name the CGI variables the backend needs and what each one carries"
  - "Identify the two requests a clone over smart HTTP makes, and the three a fetch makes"
  - "Read the first pkt-lines of an upload-pack advertisement, in protocol version 1 and version 2"
  - "Explain why an anonymous push is refused and what makes a request authenticated"
  - "Send a header with git -c http.extraHeader and store it in a repository's configuration"
  - "Say what http.receivepack set to false and to true each mean for a repository"
sources:
  - title: "Pro Git, Smart HTTP"
    url: https://git-scm.com/book/en/v2/Git-on-the-Server-Smart-HTTP
  - title: "git-http-backend(1)"
    url: https://git-scm.com/docs/git-http-backend
  - title: "Git protocol, HTTP transport"
    url: https://git-scm.com/docs/http-protocol
resources:
  - title: "git-config(1), http.extraHeader"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-httpextraHeader
    kind: reference
    note: "The option that puts an arbitrary header on every HTTP request Git makes."
  - title: "RFC 3875, The Common Gateway Interface"
    url: https://www.rfc-editor.org/rfc/rfc3875
    kind: reference
    note: "Where PATH_INFO, QUERY_STRING and the HTTP_ prefix come from."
---

## The transport that gets through

SSH needs an account and a key, and the Git protocol needs a port nobody filters. HTTP needs neither: it goes through the proxy at work, it goes through the firewall that only allows 80 and 443, and the server can decide who may do what with the same machinery it uses for everything else. That is why every hosted service offers it, and why `https://` is the URL people paste.

Git serves HTTP with one program, `git-http-backend`. It is a CGI program: it reads a request from its environment and its standard input, and writes a response to its standard output. It does not listen on a port, and it has no idea what a socket is. Something else has to accept the connection, parse the request, set the variables CGI defines and run it — Apache, nginx with a FastCGI wrapper, lighttpd, or, in this lab, a short Python program the setup has written for you.

```console runnable
$ pwd
/home/learner/lab/hosting-and-transports/http

$ ls -A
git-http.py

$ ls /srv/git/http
attic.git
yard.git

$ git ls-remote /srv/git/http/yard.git | head -2
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	HEAD
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main

$ ss -ltn sport = :8080
State Recv-Q Send-Q Local Address:Port Peer Address:Port
```

Two bare repositories under `/srv/git/http`, the adapter in the working folder, and nothing listening on port 8080.

## The glue a web server needs

The whole job of the adapter is to turn an HTTP request into an environment and a child process. It is worth reading once, because every line of it corresponds to something a real web server's configuration says.

```console runnable
$ cat git-http.py
#!/usr/bin/env python3
# A web server for one machine: every request is handed to git-http-backend, the CGI program Git
# ships for the smart HTTP protocol. A real host runs that same program behind Apache or nginx; this
# stands in for one, and prints a line per request so the conversation can be read.
import os
import subprocess
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BACKEND = "/usr/lib/git-core/git-http-backend"
ROOT = os.environ["GIT_PROJECT_ROOT"]
EXPORT_ALL = os.environ.get("GIT_HTTP_EXPORT_ALL", "")
TOKEN = os.environ.get("LAB_TOKEN", "labtoken")


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "yard-cgi"
    sys_version = ""

    def log_message(self, fmt, *args):
        pass  # the request line is printed below, without a timestamp

    def serve(self):
        path, _, query = self.path.partition("?")
        env = {
            "PATH": "/usr/bin:/bin",
            "GIT_PROJECT_ROOT": ROOT,
            "REQUEST_METHOD": self.command,
            "PATH_INFO": path,
            "QUERY_STRING": query,
            "CONTENT_TYPE": self.headers.get("Content-Type", ""),
            "REMOTE_ADDR": self.client_address[0],
        }
        if EXPORT_ALL:
            env["GIT_HTTP_EXPORT_ALL"] = EXPORT_ALL
        # the client's headers, the way CGI passes them: Git-Protocol becomes HTTP_GIT_PROTOCOL,
        # which is how a client asks for protocol version 2
        for name in ("Git-Protocol", "Accept", "Content-Encoding"):
            if self.headers.get(name):
                env["HTTP_" + name.upper().replace("-", "_")] = self.headers[name]
        # the token stands in for a password. With it the request is authenticated, and
        # git-http-backend allows a push, because it has an account to name
        user = "-"
        if self.headers.get("X-Lab-Token") == TOKEN:
            env["REMOTE_USER"] = user = "baker"
        body = b""
        if self.headers.get("Content-Length"):
            body = self.rfile.read(int(self.headers["Content-Length"]))
        elif self.headers.get("Transfer-Encoding") == "chunked":
            while (size := int(self.rfile.readline(), 16)) > 0:
                body += self.rfile.read(size)
                self.rfile.readline()
            self.rfile.readline()
        done = subprocess.run([BACKEND], input=body, stdout=subprocess.PIPE, env=env)
        head, _, payload = done.stdout.partition(b"\r\n\r\n")
        code, reason, headers = 200, "OK", []
        for line in head.decode().split("\r\n"):
            key, _, value = line.partition(": ")
            if key.lower() == "status":
                code, _, reason = value.partition(" ")
                code = int(code)
            elif key:
                headers.append((key, value))
        print(self.command, self.path, "->", code, "user=" + user, flush=True)
        self.send_response_only(code, reason)
        for key, value in headers:
            self.send_header(key, value)
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    do_GET = do_POST = serve


port = int(os.environ.get("LAB_PORT", "8080"))
ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
```

The variables are the CGI ones:

- `GIT_PROJECT_ROOT` is the directory URLs are relative to, the same idea as the daemon's base path. Apache spells it `SetEnv GIT_PROJECT_ROOT /srv/git`.
- `PATH_INFO` is the path from the URL, and `QUERY_STRING` everything after the `?`. Those two are how the backend knows which repository and which service was asked for.
- `REQUEST_METHOD`, `CONTENT_TYPE` and the request body on standard input are the rest of the request.
- `GIT_HTTP_EXPORT_ALL` says to serve every repository under the root, exactly as `--export-all` does for the daemon.
- `REMOTE_USER` is the name of the authenticated account. The web server sets it when it has checked a password; here the adapter sets it when the request carries the lab's token, which stands in for that password.
- `HTTP_GIT_PROTOCOL` is the client's `Git-Protocol` header. CGI passes request headers with an `HTTP_` prefix and dashes turned into underscores, and this one is how a client asks for protocol version 2.

The `print` line is the lab's own addition, so that the conversation can be read afterwards. What a real server writes to its access log is the same information in a different order.

## Starting it

The environment goes in front of the command, the log goes to a file, and the shell gets its prompt back.

```console runnable
$ GIT_PROJECT_ROOT=/srv/git/http GIT_HTTP_EXPORT_ALL=1 LAB_PORT=8080 python3 git-http.py > http.log 2>&1 &

$ ss -ltn sport = :8080
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      5          127.0.0.1:8080      0.0.0.0:*   

$ curl -sS -D - -o /dev/null "http://127.0.0.1:8080/yard.git/info/refs?service=git-upload-pack"
HTTP/1.1 200 OK
Expires: Fri, 01 Jan 1980 00:00:00 GMT
Pragma: no-cache
Cache-Control: no-cache, max-age=0, must-revalidate
Content-Type: application/x-git-upload-pack-advertisement
Content-Length: 556
```

The first request is the one every Git client makes before anything else, and `curl -D -` shows the response headers it got. Three of them say *do not cache this* in three different ways, because a stale ref advertisement is worse than no advertisement, and the fourth is the one that matters: `Content-Type: application/x-git-upload-pack-advertisement` is what tells the client that this server speaks the smart protocol. A plain web server with no CGI would answer the same URL with a 404, and the client would fall back to the dumb protocol, which the next lesson is about.

## What the advertisement says

The body is not text, exactly. It is pkt-lines: each one begins with its own length in four hexadecimal digits.

```console runnable
$ curl -sS "http://127.0.0.1:8080/yard.git/info/refs?service=git-upload-pack" | head -c 34; echo
001e# service=git-upload-pack
0000

$ curl -sS -H "Git-Protocol: version=2" "http://127.0.0.1:8080/yard.git/info/refs?service=git-upload-pack" | head -c 60; echo
000eversion 2
001bagent=git/2.53.0-Linux
0013ls-refs=unborn


$ cat http.log
GET /yard.git/info/refs?service=git-upload-pack -> 200 user=-
GET /yard.git/info/refs?service=git-upload-pack -> 200 user=-
GET /yard.git/info/refs?service=git-upload-pack -> 200 user=-
```

`001e` is 30, the length of that line including the four digits, and `0000` is the flush packet that ends a section. The first form is protocol version 1, where the advertisement that follows lists every ref the server has. The second is what the same URL answers when the client sends `Git-Protocol: version=2`: a list of what the server can do — `ls-refs`, `fetch` — instead of a list of refs, so a client that wants two branches out of ten thousand can ask for two. The agent line names the server's Git version, which is the only place in this lesson where the output will drift as the machine's Git is upgraded. [[protocols-and-negotiation]] takes those packets apart properly.

The adapter's log has one line per request, and all three requests so far were the same GET.

## Cloning over HTTP

The URL is the one a person would paste.

```console runnable
$ git clone http://127.0.0.1:8080/yard.git mine
Cloning into 'mine'...

$ git -C mine log --oneline -1
e709e20 Note the gate hour

$ git -C mine branch -r
  origin/HEAD -> origin/main
  origin/main
  origin/specials

$ tail -3 http.log
GET /yard.git/info/refs?service=git-upload-pack -> 200 user=-
POST /yard.git/git-upload-pack -> 200 user=-
POST /yard.git/git-upload-pack -> 200 user=-
```

Three requests for one clone: a GET to discover what the server can do, then a POST for `ls-refs` and a POST for `fetch`, both to the same `/git-upload-pack` endpoint. That is the smart protocol in one picture: discovery over GET, work over POST, and the work happens in requests the server can authorise one at a time.

A fetch that has nothing to bring back makes two of those requests, the GET and one POST.

## A push with nobody behind it

The clone is an ordinary repository with an ordinary remote.

```console runnable
$ git -C mine config set user.name "Day Baker"

$ git -C mine config set user.email day@example.com

$ printf "Compost goes out on Thursday.\n" >> mine/yard.md

$ git -C mine commit -q -a -m "Note the compost day"

$ git -C mine push
fatal: unable to access 'http://127.0.0.1:8080/yard.git/': The requested URL returned error: 403

$ tail -2 http.log
Service not enabled: 'receive-pack'
GET /yard.git/info/refs?service=git-receive-pack -> 403 user=-
```

The client is told only *error 403*. The log says what the backend thought: `Service not enabled: 'receive-pack'`. That is the rule `git-http-backend` applies when `http.receivepack` is not set in the repository — it allows a push only when the request is authenticated, which means only when `REMOTE_USER` has a value. No password was asked for and none was sent, so the request was anonymous, so the service was not enabled.

## A push with a name on it

`http.extraHeader` adds a header to every HTTP request Git makes.

```console runnable
$ git -C mine -c http.extraHeader="X-Lab-Token: labtoken" push
To http://127.0.0.1:8080/yard.git
   e709e20..8fea233  main -> main

$ tail -2 http.log
GET /yard.git/info/refs?service=git-receive-pack -> 200 user=baker
POST /yard.git/git-receive-pack -> 200 user=baker

$ git -C /srv/git/http/yard.git reflog show main --format="%gs | %gn <%ge>"
push | baker <baker@http.127.0.0.1>
```

The header carries the token, the adapter recognises it and sets `REMOTE_USER` to `baker`, and the backend allows the push. The log now shows two requests with `user=baker` instead of `user=-`, and the server recorded the push under that name: `baker <baker@http.127.0.0.1>`, an identity `git-http-backend` makes out of `REMOTE_USER` and the host it was asked for. That reflog entry only exists because the bare repository was set up with `core.logAllRefUpdates`, which a bare repository does not do by default.

On a real host the header is not where the credential lives. There it is a password or a token in the `Authorization` header, and Git gets it from a credential helper rather than from the command line — see [[configuration-and-credentials]]. The mechanism is the same: the web server authenticates the request, and the backend asks it who that was.

## Which repositories are exported

HTTP uses the same marker file as the Git daemon, and the same deliberately unhelpful answer.

```console runnable
$ pkill -x python3

$ GIT_PROJECT_ROOT=/srv/git/http LAB_PORT=8080 python3 git-http.py > http.log 2>&1 &

$ git ls-remote http://127.0.0.1:8080/yard.git
fatal: repository 'http://127.0.0.1:8080/yard.git/' not found

$ cat http.log
Repository not exported: '/srv/git/http/yard.git'
GET /yard.git/info/refs?service=git-upload-pack -> 404 user=-

$ touch /srv/git/http/yard.git/git-daemon-export-ok

$ git ls-remote http://127.0.0.1:8080/yard.git | head -2
8fea2332765937fc5564054e3be8d57780017598	HEAD
8fea2332765937fc5564054e3be8d57780017598	refs/heads/main
```

Restarted without `GIT_HTTP_EXPORT_ALL`, the backend refuses a repository that is plainly there, and the client is told `not found` — the same thing it would be told about a repository that does not exist. The reason is in the server's log only: `Repository not exported`. Touch `git-daemon-export-ok` in the bare repository and the next request is served, with nothing restarted.

## The two switches on a push

`http.receivepack` in the served repository overrides the rule about authentication, in whichever direction it is set.

```console runnable
$ git -C /srv/git/http/yard.git config set http.receivepack false

$ printf "Rye bread on Mondays.\n" >> mine/oven.md

$ git -C mine commit -q -a -m "Note the rye day"

$ git -C mine -c http.extraHeader="X-Lab-Token: labtoken" push
fatal: unable to access 'http://127.0.0.1:8080/yard.git/': The requested URL returned error: 403

$ git -C /srv/git/http/yard.git config set http.receivepack true

$ git -C mine push
To http://127.0.0.1:8080/yard.git
   8fea233..43f01e4  main -> main

$ tail -4 http.log
Service not enabled: 'receive-pack'
GET /yard.git/info/refs?service=git-receive-pack -> 403 user=baker
GET /yard.git/info/refs?service=git-receive-pack -> 200 user=-
POST /yard.git/git-receive-pack -> 200 user=-

$ git -C /srv/git/http/yard.git reflog show main --format="%gs | %gn <%ge>" | head -2
push | anonymous <anonymous@http.127.0.0.1>
push | baker <baker@http.127.0.0.1>

$ git -C /srv/git/http/yard.git config unset http.receivepack
```

Set to `false`, it refuses the push that a moment ago worked, token and all, while reads carry on — that is how a mirror is made read-only without touching the server's configuration. Set to `true`, it allows a push that carries no credential at all, and the reflog shows what that costs: `anonymous <anonymous@http.127.0.0.1>`. Git supplies the word itself, because there is nothing else to write there. Unsetting it puts the default rule back.

## Keeping the header

Typing `-c http.extraHeader=...` on every push is for trying things out.

```console runnable
$ git -C mine config set http.extraHeader "X-Lab-Token: labtoken"

$ git -C mine config get http.extraHeader
X-Lab-Token: labtoken

$ printf "Olive loaf on Fridays.\n" >> mine/oven.md

$ git -C mine commit -q -a -m "Note the olive loaf"

$ git -C mine push
To http://127.0.0.1:8080/yard.git
   43f01e4..bc03d37  main -> main

$ tail -2 http.log
GET /yard.git/info/refs?service=git-receive-pack -> 200 user=baker
POST /yard.git/git-receive-pack -> 200 user=baker
```

Stored in the repository's configuration, the header goes on every request this repository makes, and a plain `git push` works. Anything secret belongs in a credential helper instead of in a config file, which is the difference between this lab and a real token; the lesson on credentials covers where each kind goes.

## Where this leaves the service

Stop the adapter and the URL goes quiet.

```console runnable
$ pkill -x python3

$ ss -ltn sport = :8080
State Recv-Q Send-Q Local Address:Port Peer Address:Port

$ rm -f /srv/git/http/yard.git/git-daemon-export-ok

$ git -C mine log -3 --format="%s"
Note the olive loaf
Note the rye day
Note the compost day

$ ls -A
git-http.py
http.log
mine
```

The clone keeps its three commits, the server keeps everything that was pushed to it, and the marker is gone again. What a learner leaves running in this lab, the reset button takes away.

```quiz
id: http-two-requests
question: "Which requests does a clone over smart HTTP make?"
options:
  - text: "A GET of /info/refs?service=git-upload-pack, then POSTs to /git-upload-pack"
    correct: true
  - "A single GET of the repository's URL, which returns a packfile"
  - "A POST of /git-upload-pack only; the GET is for the dumb protocol"
  - "A GET for every object it needs, one request each"
explain: "Discovery happens over GET, and the work over POST. The last option describes the dumb protocol, which asks for files rather than services."
```

```quiz
id: http-anonymous-push
question: "A push over HTTP comes back as error 403 and the server log says `Service not enabled: 'receive-pack'`. Why?"
options:
  - text: "The request was not authenticated, and git-http-backend allows a push only to an authenticated user unless http.receivepack says otherwise"
    correct: true
  - "The repository has no git-daemon-export-ok marker"
  - "The web server does not pass PATH_INFO to the backend"
  - "receive-pack has to be enabled with a command-line option, as it does for the Git daemon"
explain: "The backend looks at REMOTE_USER. A missing export marker gives 404, not 403."
```

```quiz
id: http-not-found
question: "A repository is right there on disk, but every request for it comes back `not found`. What should you look at first?"
options:
  - text: "Whether GIT_HTTP_EXPORT_ALL is set or the repository has a git-daemon-export-ok file, and then the server's log, which has the real reason"
    correct: true
  - "The client's credential helper, since an unauthenticated request is reported as not found"
  - "The repository's HEAD, since a bare repository with no HEAD is skipped"
  - "The Content-Type the server sent, since a wrong one is reported as not found"
explain: "Export is checked before anything else, and the client is deliberately told nothing useful. The server log is where the reason is."
```

```quiz
id: http-receivepack-true
question: "What does `http.receivepack = true` in a served repository mean?"
options:
  - text: "Anybody who can reach the URL may push, and the reflog records the pusher as anonymous"
    correct: true
  - "Pushes are accepted only from authenticated users, which is the default"
  - "The repository accepts pushes over HTTP but not over SSH"
  - "It enables the push service and still requires a password, which the server asks for"
explain: "It is the HTTP equivalent of the daemon's --enable=receive-pack, and the identity Git writes when nobody authenticated is the word anonymous."
```

```task
id: http-serve-the-yard
title: Put the yard on a web server
goal: |
  `/srv/git/http-serve` holds `yard.git` and `attic.git`, the adapter is in the lab folder as `git-http.py`, and nothing is listening.

  Start the adapter so that `http://127.0.0.1:8081/yard.git` can be cloned: it must serve every repository under `/srv/git/http-serve`, listen on port 8081, and keep its output in `http.log` in the lab folder.
hints:
  - 'The adapter reads GIT_PROJECT_ROOT, GIT_HTTP_EXPORT_ALL and LAB_PORT from its environment.'
  - 'Environment assignments go in front of the command: NAME=value python3 git-http.py.'
  - 'Send both streams to the log and put the program in the background: > http.log 2>&1 &.'
setup: |
  HTTP_DIR=/home/learner/lab/hosting-and-transports/http-serve
  HTTP_SHAPE=stopped
  @include shared/http-start.sh
checks:
  - name: It listens on the loopback address, on port 8081
    run: ss -ltn sport = :8081 | tail -n +2 | awk '{print $4}'
    expect: |
      127.0.0.1:8081
  - name: Both repositories can be cloned over HTTP
    run: cd /home/learner/lab/hosting-and-transports/http-serve && rm -rf probe1 probe2 && git clone -q http://127.0.0.1:8081/yard.git probe1 && git clone -q http://127.0.0.1:8081/attic.git probe2 && git -C probe1 log --format=%s -1 && git -C probe2 log --format=%s -1
    expect: |
      Note the gate hour
      Note where the old books are
  - name: The log is in the lab folder
    run: grep -o -m1 'POST /yard.git/git-upload-pack -> 200 user=-' /home/learner/lab/hosting-and-transports/http-serve/http.log
    expect: |
      POST /yard.git/git-upload-pack -> 200 user=-
solution: |
  cd ~/lab/hosting-and-transports/http-serve
  GIT_PROJECT_ROOT=/srv/git/http-serve GIT_HTTP_EXPORT_ALL=1 LAB_PORT=8081 python3 git-http.py > http.log 2>&1 &
  until ss -ltn "sport = :8081" | tail -n +2 | grep -q .; do :; done
  git clone http://127.0.0.1:8081/yard.git mine
```

```task
id: http-export-one-repository
title: Publish one repository over HTTP
goal: |
  The adapter is running on port 8082 with `/srv/git/http-export` as its project root, started with no `GIT_HTTP_EXPORT_ALL`. Every request comes back `not found`.

  Make `yard.git` reachable and leave `attic.git` refused. Do not restart the adapter.
hints:
  - 'The backend checks for a marker file inside each bare repository.'
  - 'It is the same file name the Git daemon goes by.'
  - 'The adapter needs no restart: the check happens per request.'
setup: |
  HTTP_DIR=/home/learner/lab/hosting-and-transports/http-export
  HTTP_SHAPE=noexport
  HTTP_PORT=8082
  @include shared/http-start.sh
checks:
  - name: yard.git answers
    run: git ls-remote http://127.0.0.1:8082/yard.git | grep -c refs/heads/main
    expect: |
      1
  - name: The marker is what did it, and attic.git has none
    run: test -f /srv/git/http-export/yard.git/git-daemon-export-ok && git ls-remote http://127.0.0.1:8082/attic.git 2>&1 | tail -1
    expect: |
      fatal: repository 'http://127.0.0.1:8082/attic.git/' not found
solution: |
  cd ~/lab/hosting-and-transports/http-export
  touch /srv/git/http-export/yard.git/git-daemon-export-ok
  git ls-remote http://127.0.0.1:8082/yard.git
  git ls-remote http://127.0.0.1:8082/attic.git 2>&1 | tail -1
```

```task
id: http-push-with-the-token
title: Push through the server
goal: |
  The adapter is running on port 8083, and `work` in the lab folder is a clone of `yard.git` with one commit that has never left the machine. A plain `git push` is refused, because the server has nobody to attribute it to.

  Push that commit, authenticating the request with the lab's token, `labtoken`, in the header `X-Lab-Token`. Leave the repository's own configuration alone.
hints:
  - 'git -c <name>=<value> sets a configuration value for one command only.'
  - 'The option that adds a header to every HTTP request is http.extraHeader.'
  - 'Its value is the whole header line, name and value: "X-Lab-Token: labtoken".'
setup: |
  HTTP_DIR=/home/learner/lab/hosting-and-transports/http-push
  HTTP_SHAPE=topush
  HTTP_PORT=8083
  @include shared/http-start.sh
checks:
  - name: The server has the commit, and the header was not left behind
    run: git -C /srv/git/http-push/yard.git log --format=%s -1 main && (git -C /home/learner/lab/hosting-and-transports/http-push/work config get http.extraHeader; echo "stored=$?")
    expect: |
      Note the compost day
      stored=1
  - name: The push was an authenticated one
    run: grep -o -m1 'POST /yard.git/git-receive-pack -> 200 user=baker' /home/learner/lab/hosting-and-transports/http-push/http.log
    expect: |
      POST /yard.git/git-receive-pack -> 200 user=baker
solution: |
  cd ~/lab/hosting-and-transports/http-push/work
  git -c http.extraHeader="X-Lab-Token: labtoken" push
  git log --oneline -1 origin/main
```

```task
id: http-close-the-push-door
title: Make the repository read-only over HTTP
goal: |
  The adapter is running on port 8084 and `work` in the lab folder has one commit to push. The token works: an authenticated push would be accepted.

  Make `yard.git` read-only over HTTP, so that a push is refused even with the token, while a clone still works. Do not stop the adapter, and do not change the token.
hints:
  - 'The decision can be made in the served repository itself, with one configuration value.'
  - 'The value git-http-backend reads for the push service is http.receivepack.'
  - 'Set it in the bare repository on the server, not in the clone.'
setup: |
  HTTP_DIR=/home/learner/lab/hosting-and-transports/http-readonly
  HTTP_SHAPE=topush
  HTTP_PORT=8084
  @include shared/http-start.sh
checks:
  - name: Even an authenticated push is refused
    run: 'cd /home/learner/lab/hosting-and-transports/http-readonly/work && git -c http.extraHeader="X-Lab-Token: labtoken" push 2>&1 | tail -1'
    expect: |
      fatal: unable to access 'http://127.0.0.1:8084/yard.git/': The requested URL returned error: 403
  - name: Reading still works, and the switch is in the repository
    run: git -C /srv/git/http-readonly/yard.git config get http.receivepack && cd /home/learner/lab/hosting-and-transports/http-readonly && rm -rf probe && git clone -q http://127.0.0.1:8084/yard.git probe && git -C probe log --format=%s -1
    expect: |
      false
      Note the gate hour
solution: |
  cd ~/lab/hosting-and-transports/http-readonly
  git -C /srv/git/http-readonly/yard.git config set http.receivepack false
  git -C work -c http.extraHeader="X-Lab-Token: labtoken" push 2>&1 | tail -1
  git ls-remote http://127.0.0.1:8084/yard.git | head -1
```
