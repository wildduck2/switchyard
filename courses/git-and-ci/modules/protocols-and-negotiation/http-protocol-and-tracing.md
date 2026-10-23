---
id: http-protocol-and-tracing
title: "HTTP protocol and tracing"
summary: "Over HTTP the same protocol travels in a different envelope: one GET to discover the refs, then a POST per command. This lesson reads both halves at once — `GIT_TRACE_CURL` on the client and a request log on the loopback CGI server — tells the two advertisement forms apart, watches a push fail for want of an authenticated user, and shows exactly which parts of a trace are redacted and which are not."
minutes: 110
objectives:
  - "Fetch the smart HTTP advertisement with `curl` and tell the version 0 and version 2 forms apart"
  - "Read a `GIT_TRACE_CURL` trace and name the discovery GET and each POST in a fetch"
  - "Correlate the client's trace with the CGI server's own request log"
  - "Identify the `Content-Type` of an advertisement, a request and a result"
  - "Use `GIT_TRACE_CURL_NO_DATA` to drop the bodies, and read the pkt-lines when you keep them"
  - "Explain why an anonymous push is refused with 403 before any object is sent"
  - "Verify what `GIT_TRACE_REDACT` hides, and redact what it does not before sharing a trace"
sources:
  - title: "git-http-backend(1)"
    url: https://git-scm.com/docs/git-http-backend
  - title: "gitprotocol-http(5)"
    url: https://git-scm.com/docs/gitprotocol-http
  - title: "git(1), GIT_TRACE_CURL and GIT_TRACE_REDACT"
    url: https://git-scm.com/docs/git#Documentation/git.txt-codeGITTRACECURLcode
resources:
  - title: "git-config(1), http.extraHeader"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-httpextraHeader
    kind: reference
    note: "The way a header is added to every request, used twice in this lesson."
  - title: "curl(1)"
    url: https://curl.se/docs/manpage.html
    kind: reference
    note: "For the requests made by hand here: -D to keep the headers, -H to add one."
---

## A web server on one machine

```console runnable
$ ls
git-http.py
http.log
srv
work

$ ss -ltn "sport = :8181" | tail -n +2
LISTEN 0      5          127.0.0.1:8181      0.0.0.0:*

$ wc -l < http.log
0

$ git -C work remote -v
origin	http://127.0.0.1:8181/yard.git (fetch)
origin	http://127.0.0.1:8181/yard.git (push)

$ git -C work log --oneline --all --decorate | head -3
621491b (extra) yard: the extra
b04b4d2 (origin/topic) yard: the topic
19f0686 (HEAD -> main, tag: v1, origin/main, origin/HEAD) yard: entry 3

$ sed -n "/env = {/,/}/p" git-http.py
        env = {
            "PATH": "/usr/bin:/bin",
            "GIT_PROJECT_ROOT": ROOT,
            "GIT_HTTP_EXPORT_ALL": "1",
            "REQUEST_METHOD": self.command,
            "PATH_INFO": path,
            "QUERY_STRING": query,
            "CONTENT_TYPE": self.headers.get("Content-Type", ""),
            "REMOTE_ADDR": self.client_address[0],
        }
```

The lab is a Git host in four files. `srv` holds the bare repository, `work` is a clone of it whose `origin` is an HTTP URL, `git-http.py` is a short Python program listening on 127.0.0.1 port 8181, and `http.log` is where that program records one line per request — empty so far, because nothing has made one.

The server does almost nothing itself. Every request is handed to `git-http-backend`, the CGI program Git ships for the smart HTTP protocol, and the environment it builds is the whole interface: the method, the path, the query string, the content type and where the request came from, plus `GIT_PROJECT_ROOT` to say which directory holds the repositories. Apache, nginx and lighttpd pass the same variables; [[hosting-and-transports]] sets one of these up as a service.

`work` is one commit behind the server on `main` and has a branch of its own, `extra`, that the server has never seen. That gives us a fetch with real work to do and a push to be refused.

## Two advertisements at one URL

```console runnable
$ U=http://127.0.0.1:8181/yard.git

$ curl -s -D - -o /dev/null "$U/info/refs?service=git-upload-pack" | tr -d "\r"
HTTP/1.1 200 OK
Expires: Fri, 01 Jan 1980 00:00:00 GMT
Pragma: no-cache
Cache-Control: no-cache, max-age=0, must-revalidate
Content-Type: application/x-git-upload-pack-advertisement
Content-Length: 553


$ curl -s "$U/info/refs?service=git-upload-pack" | cat -v | head -3
001e# service=git-upload-pack
0000011142cad0fbcf7ae7c54d6a02fadb17ce711c2aff45 HEAD^@multi_ack thin-pack side-band side-band-64k ofs-delta shallow deepen-since deepen-not deepen-relative no-progress include-tag multi_ack_detailed no-done symref=HEAD:refs/heads/main object-format=sha1 agent=git/2.53.0-Linux
003d42cad0fbcf7ae7c54d6a02fadb17ce711c2aff45 refs/heads/main

$ curl -s "$U/info/refs?service=git-upload-pack" | wc -c
553

$ curl -s -H "Git-Protocol: version=2" "$U/info/refs?service=git-upload-pack" | cat -v; print
000eversion 2
001bagent=git/2.53.0-Linux
0013ls-refs=unborn
0020fetch=shallow wait-for-done
0012server-option
0017object-format=sha1
0000

$ curl -s -H "Git-Protocol: version=2" "$U/info/refs?service=git-upload-pack" | wc -c
137

$ tail -3 http.log
GET /yard.git/info/refs?service=git-upload-pack -> 200 user=-
GET /yard.git/info/refs?service=git-upload-pack -> 200 user=-
GET /yard.git/info/refs?service=git-upload-pack -> 200 user=-
```

The discovery request is a plain GET of `info/refs` with the service as a query parameter, and `curl` can make it. The response headers say a great deal: `Expires` in 1980 and `Cache-Control: no-cache, max-age=0, must-revalidate`, because a ref advertisement must never be served from a cache, and `Content-Type: application/x-git-upload-pack-advertisement`, which is how the client knows it is talking to a smart server rather than reading a static directory.

The body is pkt-lines, and the first of them is the only part HTTP adds to the protocol: `001e# service=git-upload-pack`, then a flush, then the advertisement the previous lessons took apart — `HEAD` with its capabilities, each ref, the peeled tag. 553 bytes in all.

Now add one request header. `Git-Protocol: version=2` and the same URL answers with the version 2 advertisement instead: seven pkt-lines, 137 bytes, the capability list from the protocol v2 lesson. One header, a different conversation — and since CGI passes it to the backend as `HTTP_GIT_PROTOCOL`, a server that forgets to forward that header silently downgrades every client to version 0.

## What a trace looks like

```console runnable
$ GIT_TRACE_CURL=1 GIT_TRACE_CURL_NO_DATA=1 git -C work ls-remote origin > /dev/null 2> lsr.txt

$ head -8 lsr.txt
23:15:09.962767 http.c:890              == Info: Could not find host 127.0.0.1 in the .netrc file; using defaults
23:15:09.962847 http.c:890              == Info:   Trying 127.0.0.1:8181...
23:15:09.962903 http.c:890              == Info: Established connection to 127.0.0.1 (127.0.0.1 port 8181) from 127.0.0.1 port 49120
23:15:09.962912 http.c:890              == Info: using HTTP/1.x
23:15:09.962930 http.c:837              => Send header, 0000000204 bytes (0x000000cc)
23:15:09.962933 http.c:849              => Send header: GET /yard.git/info/refs?service=git-upload-pack HTTP/1.1
23:15:09.962933 http.c:849              => Send header: Host: 127.0.0.1:8181
23:15:09.962934 http.c:849              => Send header: User-Agent: git/2.53.0

$ grep -o "=> Send header: .*" lsr.txt
=> Send header: GET /yard.git/info/refs?service=git-upload-pack HTTP/1.1
=> Send header: Host: 127.0.0.1:8181
=> Send header: User-Agent: git/2.53.0
=> Send header: Accept: */*
=> Send header: Accept-Encoding: deflate, gzip, br, zstd
=> Send header: Pragma: no-cache
=> Send header: Git-Protocol: version=2
=> Send header: POST /yard.git/git-upload-pack HTTP/1.1
=> Send header: Host: 127.0.0.1:8181
=> Send header: User-Agent: git/2.53.0
=> Send header: Accept-Encoding: deflate, gzip, br, zstd
=> Send header: Content-Type: application/x-git-upload-pack-request
=> Send header: Accept: application/x-git-upload-pack-result
=> Send header: Git-Protocol: version=2
=> Send header: Content-Length: 108

$ grep -o "<= Recv header: HTTP.*" lsr.txt
<= Recv header: HTTP/1.1 200 OK
<= Recv header: HTTP/1.1 200 OK

$ tail -2 http.log
GET /yard.git/info/refs?service=git-upload-pack -> 200 user=-
POST /yard.git/git-upload-pack -> 200 user=-
```

`GIT_TRACE_CURL=1` prints what curl sends and receives; `GIT_TRACE_CURL_NO_DATA=1` keeps the headers and drops the bodies. The first eight lines are the connection itself: the `.netrc` lookup, the connect to 127.0.0.1:8181, the HTTP version, then the request. Your timestamps and the source port will differ from the ones above; nothing else here does.

Filtered down to the lines the client sent, one `git ls-remote` is two exchanges. The GET is the discovery, and it carries `Git-Protocol: version=2`, which is how a real client asks for the newer protocol — the same header we added by hand with curl. Then a POST to `/yard.git/git-upload-pack` with `Content-Type: application/x-git-upload-pack-request` and a `Content-Length` of 108, because over HTTP every command is a separate request with a body. Both got `200 OK`, and the server's own log shows the same two requests from the other side.

## A fetch is three requests

```console runnable
$ GIT_TRACE_CURL=1 GIT_TRACE_CURL_NO_DATA=1 git -C work fetch -q origin main 2> fetch.txt

$ grep -o "=> Send header: \(GET\|POST\) .*" fetch.txt
=> Send header: GET /yard.git/info/refs?service=git-upload-pack HTTP/1.1
=> Send header: POST /yard.git/git-upload-pack HTTP/1.1
=> Send header: POST /yard.git/git-upload-pack HTTP/1.1

$ grep -o "Send header: Content-Type: .*\|Send header: Accept: .*" fetch.txt
Send header: Accept: */*
Send header: Content-Type: application/x-git-upload-pack-request
Send header: Accept: application/x-git-upload-pack-result
Send header: Content-Type: application/x-git-upload-pack-request
Send header: Accept: application/x-git-upload-pack-result

$ grep -o "Recv header: Content-Type: .*" fetch.txt
Recv header: Content-Type: application/x-git-upload-pack-advertisement
Recv header: Content-Type: application/x-git-upload-pack-result
Recv header: Content-Type: application/x-git-upload-pack-result

$ tail -3 http.log
GET /yard.git/info/refs?service=git-upload-pack -> 200 user=-
POST /yard.git/git-upload-pack -> 200 user=-
POST /yard.git/git-upload-pack -> 200 user=-

$ git -C work log --oneline -1 origin/main
42cad0f yard: entry 4
```

The same trace over a fetch that has work to do: one GET and *two* POSTs. Over protocol v2 each command is its own request — the first POST is `command=ls-refs`, asking what the refs are now, and the second is `command=fetch`, the negotiation and the packfile. The server log agrees, and `origin/main` has moved to `yard: entry 4`.

The content types name the three documents of the smart protocol. The client asks with `Content-Type: application/x-git-upload-pack-request` and says it will accept `application/x-git-upload-pack-result`; the server answers the discovery with `-advertisement` and both POSTs with `-result`. A reverse proxy that rewrites or buffers those content types is the usual cause of a fetch that works locally and hangs through the front door.

This is why HTTP transfers are called stateless: `upload-pack` is started again for every POST, and anything the client wants it to remember has to be sent again. A negotiation that takes several rounds over SSH takes several POSTs here.

## Keeping the bodies

```console runnable
$ GIT_TRACE_CURL=1 git -C work ls-remote origin > /dev/null 2> withdata.txt

$ grep -c "" withdata.txt; grep -c "" lsr.txt
71
57

$ grep -o "=> Send data: .*" withdata.txt | head -3
=> Send data: 0014command=ls-refs.001aagent=git/2.53.0-Linux0016object-for
=> Send data: mat=sha100010009peel.000csymrefs.000bunborn.0000

$ grep -o "<= Recv data: .*" withdata.txt | head -3
<= Recv data: 000eversion 2.001bagent=git/2.53.0-Linux.0013ls-refs=unborn.
<= Recv data: 0020fetch=shallow wait-for-done.0012server-option.0017object
<= Recv data: -format=sha1.0000

$ GIT_TRACE_PACKET=1 git -C work ls-remote origin 2>&1 | sed "s/.*packet: *//" | grep "^ls-remote" | head -8
ls-remote< version 2
ls-remote< agent=git/2.53.0-Linux
ls-remote< ls-refs=unborn
ls-remote< fetch=shallow wait-for-done
ls-remote< server-option
ls-remote< object-format=sha1
ls-remote< 0000
ls-remote> command=ls-refs
```

Drop `GIT_TRACE_CURL_NO_DATA` and the same `ls-remote` trace grows from 57 lines to 71: the extra lines are the bodies, printed in chunks of sixty-odd characters with every unprintable byte shown as a dot.

Read them anyway. The request is `0014command=ls-refs` then the agent, the object format, a `0001` delimiter — the dot between `0001` and `0009peel` — then `peel`, `symrefs`, `unborn` and a flush. The reply is the version 2 advertisement again. These are the same packets `GIT_TRACE_PACKET=1` prints, which is the last command above, and the comparison is the point of this lesson: HTTP changes the envelope and not the letter. When you are debugging the protocol, trace packets; when you are debugging the transport — a proxy, a status code, a header — trace curl.

## A push needs a user

```console runnable
$ git -C work push origin extra; print "status $?"
fatal: unable to access 'http://127.0.0.1:8181/yard.git/': The requested URL returned error: 403
status 128

$ tail -1 http.log
GET /yard.git/info/refs?service=git-receive-pack -> 403 user=-

$ git -C work -c http.extraHeader="X-Lab-Token: labtoken" push origin extra; print "status $?"
To http://127.0.0.1:8181/yard.git
 * [new branch]      extra -> extra
status 0

$ tail -2 http.log
GET /yard.git/info/refs?service=git-receive-pack -> 200 user=baker
POST /yard.git/git-receive-pack -> 200 user=baker

$ git -C srv/yard.git log --oneline -1 extra
621491b yard: the extra
```

Pushing fails before a single object leaves the machine. The client gets `403` on the *discovery* request, and the server log says why by naming the service: `git-receive-pack` is not enabled for an anonymous request. That is `git-http-backend`'s rule — it serves fetches to anyone when `GIT_HTTP_EXPORT_ALL` is set, and it refuses a push unless the web server has authenticated the request and passed a user in `REMOTE_USER`.

This lab's server treats a request carrying the `X-Lab-Token` header as authenticated, and `http.extraHeader` is how a client adds a header to every request. With it the discovery answers `200` with `user=baker`, the POST follows, and the branch lands. On a real host the header would be `Authorization`, filled in by a credential helper — which is the subject of [[configuration-and-credentials]] — and the server's rule would be the same one.

## What a trace hides, and what it does not

```console runnable
$ GIT_TRACE_CURL=1 GIT_TRACE_CURL_NO_DATA=1 git -C work -c http.extraHeader="Authorization: Basic labpass" ls-remote origin > /dev/null 2> auth.txt

$ grep -o "Send header: Authorization.*" auth.txt | head -1
Send header: Authorization: Basic <redacted>

$ GIT_TRACE_CURL=1 GIT_TRACE_CURL_NO_DATA=1 git -C work -c http.extraHeader="X-Lab-Token: labtoken" ls-remote origin > /dev/null 2> token.txt

$ grep -o "Send header: X-Lab-Token.*" token.txt | head -1
Send header: X-Lab-Token: labtoken

$ GIT_TRACE_REDACT=0 GIT_TRACE_CURL=1 GIT_TRACE_CURL_NO_DATA=1 git -C work -c http.extraHeader="Authorization: Basic labpass" ls-remote origin > /dev/null 2> raw.txt

$ grep -o "Send header: Authorization.*" raw.txt | head -1
Send header: Authorization: Basic labpass

$ grep -o "Send header: X-Lab-Token.*" token.txt | head -1 | sed -E "s/(X-Lab-Token:) .*/\1 <redacted>/"
Send header: X-Lab-Token: <redacted>
```

Git knows that traces get pasted into bug reports. An `Authorization` header is replaced with `<redacted>` in the trace by default, so the credential never reaches the log — and the same is done for cookies and the proxy variant.

The second command is the warning. `X-Lab-Token` is a custom header, Git has no way to know it carries a secret, and it is printed in full. Any scheme that puts a token in a header of its own, or in a query parameter, lands in the trace in clear text.

The third command proves that the redaction is a setting and not a law: `GIT_TRACE_REDACT=0` turns it off and the `Authorization` value is printed as sent. The value here is the lab's stand-in password, and it is the only safe kind to try that on. The rule that follows is short: a trace is a credential-bearing document. Keep it out of a ticket, or run it through a filter first — the last command is the smallest one that will do, a `sed` that rewrites the value of the header it knows about.

## When the repository is not there

```console runnable
$ git -C work ls-remote http://127.0.0.1:8181/nope.git; print "status $?"
fatal: repository 'http://127.0.0.1:8181/nope.git/' not found
status 128

$ tail -2 http.log
Not a git repository: '/home/learner/lab/protocols-and-negotiation/tracing/srv/nope.git'
GET /nope.git/info/refs?service=git-upload-pack -> 404 user=-

$ curl -s -o /dev/null -w "%{http_code}\n" "http://127.0.0.1:8181/nope.git/info/refs?service=git-upload-pack"
404

$ GIT_CURL_VERBOSE=1 git -C work ls-remote origin 2>&1 >/dev/null | grep -c "Send header"
19
```

A missing repository is a `404`, which the client reports as `repository … not found` with status 128, and the server log shows both halves: the backend's complaint that the path is not a Git repository, and the status code that went back. A `403` means *there but refused*, as the push above was, and the difference between the two is the first thing to establish when a URL does not work.

`GIT_CURL_VERBOSE=1` is the older name for the same switch and still works — nineteen header lines for one `ls-remote`, the same trace under a different variable. Reach for whichever you remember; what matters is reading the status codes and the content types before blaming Git.

## Practice

```task
id: http-count-the-requests
title: Count the requests in a fetch
goal: |
  `~/lab/protocols-and-negotiation/trace` holds the adapter on port 8182, the repository under `srv`, and `work`, a clone one commit behind on `main`. `http.log` is empty.

  Fetch `main` in `work` with curl tracing on, then describe the exchange from both sides. Write four files in the lab directory:

  - `methods.txt`: the HTTP methods the server logged, in order, separated by commas;
  - `url.txt`: the path the POST requests went to;
  - `ctype.txt`: the `Content-Type` the server returned for the discovery request;
  - `tip.txt`: the subject of the commit `origin/main` points at after the fetch.
hints:
  - '`GIT_TRACE_CURL=1 GIT_TRACE_CURL_NO_DATA=1 git -C work fetch -q origin main` writes its trace to standard error.'
  - 'Each line of `http.log` starts with the method; `cut -d" " -f1 | paste -sd,` joins them.'
  - 'In the trace, the response header you want is on a line matching `Recv header: Content-Type:` — the advertisement one, not the result.'
checks:
  - name: One GET and two POSTs
    run: "cd /home/learner/lab/protocols-and-negotiation/trace && cat methods.txt"
    expect: "GET,POST,POST"
  - name: Both POSTs to the service
    run: "cd /home/learner/lab/protocols-and-negotiation/trace && cat url.txt"
    expect: "/yard.git/git-upload-pack"
  - name: The advertisement content type
    run: "cd /home/learner/lab/protocols-and-negotiation/trace && cat ctype.txt"
    expect: "application/x-git-upload-pack-advertisement"
  - name: And the fetch landed
    run: "cd /home/learner/lab/protocols-and-negotiation/trace && cat tip.txt"
    expect: "yard: entry 4"
setup: |
  TRACE_DIR=/home/learner/lab/protocols-and-negotiation/trace
  TRACE_PORT=8182
  @include shared/trace-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/trace
  GIT_TRACE_CURL=1 GIT_TRACE_CURL_NO_DATA=1 git -C work fetch -q origin main 2> fetch.txt
  cut -d" " -f1 http.log | paste -sd, > methods.txt
  grep "^POST" http.log | head -1 | cut -d" " -f2 > url.txt
  grep -o "Recv header: Content-Type: .*advertisement" fetch.txt | head -1 | sed "s/.*Content-Type: //" > ctype.txt
  git -C work log --format=%s -1 origin/main > tip.txt
  cat methods.txt url.txt ctype.txt tip.txt
```

```task
id: http-two-advertisements
title: Ask for both advertisements
goal: |
  `~/lab/protocols-and-negotiation/types` holds the same lab with the adapter on port 8183.

  Using `curl` alone, fetch the ref advertisement of `yard.git` twice from the same URL — once as a plain request and once asking for protocol version 2 — and measure both. Write four files in the lab directory:

  - `v0.txt`: the size in bytes of the plain response body;
  - `v2.txt`: the size of the version 2 response body;
  - `service.txt`: the first line of the plain body;
  - `first.txt`: the first line of the version 2 body.
hints:
  - 'The URL is `http://127.0.0.1:8183/yard.git/info/refs?service=git-upload-pack`, and it needs quoting because of the question mark.'
  - 'A client asks for the newer protocol with one request header: `-H "Git-Protocol: version=2"`.'
  - '`wc -c` counts the body curl writes to standard output; `head -1` takes its first line.'
checks:
  - name: The version 0 advertisement
    run: "cd /home/learner/lab/protocols-and-negotiation/types && cat v0.txt"
    expect: "553"
  - name: The version 2 advertisement
    run: "cd /home/learner/lab/protocols-and-negotiation/types && cat v2.txt"
    expect: "137"
  - name: HTTP adds one pkt-line
    run: "cd /home/learner/lab/protocols-and-negotiation/types && cat service.txt"
    expect: "001e# service=git-upload-pack"
  - name: And version 2 opens differently
    run: "cd /home/learner/lab/protocols-and-negotiation/types && cat first.txt"
    expect: "000eversion 2"
setup: |
  TRACE_DIR=/home/learner/lab/protocols-and-negotiation/types
  TRACE_PORT=8183
  @include shared/trace-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/types
  U="http://127.0.0.1:8183/yard.git/info/refs?service=git-upload-pack"
  curl -s "$U" | wc -c > v0.txt
  curl -s -H "Git-Protocol: version=2" "$U" | wc -c > v2.txt
  curl -s "$U" | head -1 > service.txt
  curl -s -H "Git-Protocol: version=2" "$U" | head -1 > first.txt
  cat v0.txt v2.txt service.txt first.txt
```

```task
id: http-push-needs-a-user
title: Be refused, then authenticate
goal: |
  `~/lab/protocols-and-negotiation/authed` holds the same lab with the adapter on port 8184. `work` has a branch `extra` that the server has never seen.

  Push `extra` twice: once as the client stands, and once adding the header this lab's server accepts as authentication, `X-Lab-Token: labtoken`. Write four files in the lab directory:

  - `anon.txt`: the exit status of the first push;
  - `code.txt`: the status code the server logged for it;
  - `user.txt`: the user the server logged on the successful POST;
  - `pushed.txt`: the subject of `extra` in `srv/yard.git` afterwards.
hints:
  - 'The push fails on the discovery request, so the log line to read is the `GET` one, and its status code is the fourth field.'
  - '`git -c http.extraHeader="X-Lab-Token: labtoken" push …` adds the header to every request of that one command.'
  - 'The log line for a request the server treated as authenticated ends with the user it passed to the backend.'
checks:
  - name: The push failed
    run: "cd /home/learner/lab/protocols-and-negotiation/authed && cat anon.txt"
    expect: "128"
  - name: Refused, not missing
    run: "cd /home/learner/lab/protocols-and-negotiation/authed && cat code.txt"
    expect: "403"
  - name: The second attempt had a user
    run: "cd /home/learner/lab/protocols-and-negotiation/authed && cat user.txt"
    expect: "baker"
  - name: And the branch arrived
    run: "cd /home/learner/lab/protocols-and-negotiation/authed && cat pushed.txt"
    expect: "yard: the extra"
setup: |
  TRACE_DIR=/home/learner/lab/protocols-and-negotiation/authed
  TRACE_PORT=8184
  @include shared/trace-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/authed
  git -C work push origin extra > /dev/null 2>&1
  echo $? > anon.txt
  grep "service=git-receive-pack" http.log | head -1 | cut -d" " -f4 > code.txt
  git -C work -c http.extraHeader="X-Lab-Token: labtoken" push -q origin extra
  grep "^POST" http.log | tail -1 | sed "s/.*user=//" > user.txt
  git -C srv/yard.git log --format=%s -1 extra > pushed.txt
  cat anon.txt code.txt user.txt pushed.txt
```

```task
id: http-redact-a-trace
title: Redact a trace before sharing it
goal: |
  `~/lab/protocols-and-negotiation/safe` holds the same lab with the adapter on port 8185.

  Run `git ls-remote origin` four times with curl tracing on: once adding an `Authorization` header, once adding `X-Lab-Token: labtoken`, once with the bodies dropped, and once with them kept. Then show what the trace gives away. Write four files in the lab directory:

  - `auth.txt`: the `Authorization` line from the first trace, from `Authorization` to the end;
  - `custom.txt`: the `X-Lab-Token` line from the second, from `X-Lab-Token` to the end;
  - `filtered.txt`: that same line with its value replaced by `<redacted>`;
  - `nodata.txt`: two lines — how many body lines the trace has when the bodies are dropped, and the word `kept` if a trace taken without `GIT_TRACE_CURL_NO_DATA` has any.
hints:
  - 'Use `Basic labpass` as the `Authorization` value — a stand-in, never a real one — and compare what the two traces print.'
  - '`grep -o "Authorization.*"` keeps the header and its value and drops the timestamp.'
  - 'A filter is one substitution: `sed -E "s/(X-Lab-Token:) .*/\1 <redacted>/"`.'
  - 'A body line is one that says `Send data` or `Recv data`; `grep -E -o "(Send|Recv) data" FILE | wc -l` counts them without failing when there are none.'
checks:
  - name: Git redacts what it knows
    run: "cd /home/learner/lab/protocols-and-negotiation/safe && cat auth.txt"
    expect: "Authorization: Basic <redacted>"
  - name: And prints what it does not
    run: "cd /home/learner/lab/protocols-and-negotiation/safe && cat custom.txt"
    expect: "X-Lab-Token: labtoken"
  - name: So you redact it yourself
    run: "cd /home/learner/lab/protocols-and-negotiation/safe && cat filtered.txt"
    expect: "X-Lab-Token: <redacted>"
  - name: Headers only, no bodies
    run: "cd /home/learner/lab/protocols-and-negotiation/safe && cat nodata.txt"
    expect: |
      0
      kept
setup: |
  TRACE_DIR=/home/learner/lab/protocols-and-negotiation/safe
  TRACE_PORT=8185
  @include shared/trace-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/safe
  GIT_TRACE_CURL=1 GIT_TRACE_CURL_NO_DATA=1 git -C work -c http.extraHeader="Authorization: Basic labpass" ls-remote origin > /dev/null 2> auth-trace.txt
  grep -o "Authorization.*" auth-trace.txt | head -1 > auth.txt
  GIT_TRACE_CURL=1 GIT_TRACE_CURL_NO_DATA=1 git -C work -c http.extraHeader="X-Lab-Token: labtoken" ls-remote origin > /dev/null 2> token-trace.txt
  grep -o "X-Lab-Token.*" token-trace.txt | head -1 > custom.txt
  sed -E "s/(X-Lab-Token:) .*/\1 <redacted>/" custom.txt > filtered.txt
  GIT_TRACE_CURL=1 GIT_TRACE_CURL_NO_DATA=1 git -C work ls-remote origin > /dev/null 2> nodata-trace.txt
  GIT_TRACE_CURL=1 git -C work ls-remote origin > /dev/null 2> withdata-trace.txt
  grep -E -o "(Send|Recv) data" nodata-trace.txt | wc -l > nodata.txt
  grep -E -q "(Send|Recv) data" withdata-trace.txt && printf 'kept\n' >> nodata.txt
  cat auth.txt custom.txt filtered.txt nodata.txt
```

```quiz
id: http-three-requests
question: "A `git fetch` over HTTP that actually transfers objects makes three requests. What are they?"
options:
  - id: a
    text: "A GET of `info/refs` to discover the refs, a POST carrying `command=ls-refs`, and a POST carrying `command=fetch`"
    correct: true
  - id: b
    text: "A GET of `info/refs`, a POST with the wants and haves, and a GET of the packfile"
  - id: c
    text: "Three POSTs, one per negotiation round, with discovery folded into the first"
  - id: d
    text: "A HEAD to check the cache, a GET of `info/refs` and a POST of the whole fetch"
explanation: |
  Discovery is always a GET, and over protocol v2 each command is a POST of its own, because HTTP keeps no state between requests. That is also why a negotiation needing several rounds costs several POSTs: `upload-pack` is started fresh for each one and has to be told everything again.
```

```quiz
id: http-advertisement-version
question: "The same `info/refs` URL returned 553 bytes to `curl` and 137 to Git. Why?"
options:
  - id: a
    text: "Git sent `Git-Protocol: version=2`, so the server answered with the version 2 advertisement instead of the version 0 one"
    correct: true
  - id: b
    text: "The 137-byte reply was served from the cache, with the refs left out"
  - id: c
    text: "curl asked for the dumb protocol, which lists every ref, while Git asked for the smart one"
  - id: d
    text: "Git sends `Accept-Encoding`, so its copy was compressed"
explanation: |
  One request header decides it. The version 2 advertisement lists capabilities and no refs at all — the client asks for refs afterwards with `ls-refs` — which is why it is so much shorter. CGI hands the header to the backend as `HTTP_GIT_PROTOCOL`, so a front end that drops unknown headers quietly downgrades every client.
```

```quiz
id: http-403-vs-404
question: "A push over HTTP fails with `403` on the discovery request, before any object is sent. What does that mean?"
options:
  - id: a
    text: "`git-http-backend` will not serve `git-receive-pack` to a request the web server has not authenticated"
    correct: true
  - id: b
    text: "The repository does not exist at that path"
  - id: c
    text: "The branch being pushed is protected by a hook"
  - id: d
    text: "The client's protocol version is too old for a push"
explanation: |
  A fetch is served to anyone when the repository is exported; a push needs `REMOTE_USER`, which only the web server can set, so an unauthenticated push is refused at the door. `404` would mean the path is not a repository — distinguishing the two codes is the first step in debugging a URL that does not work.
```

```quiz
id: http-redaction-limits
question: "You are about to paste a `GIT_TRACE_CURL` trace into a ticket. What do you check?"
options:
  - id: a
    text: "That no secret travels in a header Git does not know about, since only `Authorization`, the proxy variant and cookies are redacted by default"
    correct: true
  - id: b
    text: "Nothing — Git redacts every header value, and the bodies are hexadecimal"
  - id: c
    text: "That `GIT_TRACE_REDACT=0` was set, which is what turns the redaction on"
  - id: d
    text: "Only the response headers, since requests are never logged"
explanation: |
  The default redaction covers the headers Git knows carry credentials, and nothing else: a token in a custom header or a query parameter is printed in full. `GIT_TRACE_REDACT=0` removes even that protection. Treat a trace as a credential-bearing document and filter it yourself before it leaves your machine.
```
