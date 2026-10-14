---
id: engine-api-with-curl
title: The Engine API with curl
summary: "Every docker command is an HTTP request to the daemon's REST API, and anything that can speak HTTP over a Unix socket can make the same requests. Learn to call the API with curl: its versions, listing with filters, creating, starting and waiting for a container, reading its logs in the API's stream format, following events, and reading its errors."
minutes: 32
objectives:
  - Call the Engine API over the Unix socket with curl, and choose an API version
  - Create, start, wait for and remove a container through the API
  - Read container logs in the multiplexed stream format, and follow events
  - "Tell the API's three kinds of failure apart: a status code, an error in a stream, and a field it silently ignored"
sources:
  - title: Develop with Docker Engine API
    url: https://docs.docker.com/reference/api/engine/
  - title: Engine API examples
    url: https://docs.docker.com/reference/api/engine/sdk/examples/
resources:
  - title: Engine API v1.56 reference
    url: https://docs.docker.com/reference/api/engine/version/v1.56/
    kind: reference
    note: "Every endpoint, its parameters and its responses, generated from the OpenAPI spec."
  - title: "curl: --unix-socket"
    url: https://curl.se/docs/manpage.html#--unix-socket
    kind: reference
    note: "Sending HTTP over a Unix socket."
---

## The API behind every command

[[engine-administration]] turned on debug logging and watched `docker ps` become `GET /v1.56/containers/json`. The CLI is one client of the **Engine API**; Compose, buildx, your IDE and every SDK are others. With curl you can make the same requests: `--unix-socket` sends HTTP over the socket, and the host name in the URL is ignored, so `localhost` does.

```console runnable
$ curl -s --unix-socket /var/run/docker.sock http://localhost/version | jq -c '{Version, ApiVersion, MinAPIVersion, GitCommit, Os, Arch, KernelVersion}'
{"Version":"29.8.1","ApiVersion":"1.56","MinAPIVersion":"1.40","GitCommit":"464cd50","Os":"linux","Arch":"arm64","KernelVersion":"6.12.76-linuxkit"}
$ curl -si --unix-socket /var/run/docker.sock http://localhost/_ping
HTTP/1.1 200 OK
Api-Version: 1.56
Builder-Version: 2
Cache-Control: no-cache, no-store, must-revalidate
Docker-Experimental: false
Ostype: linux
Pragma: no-cache
Server: Docker/29.8.1 (linux)
Swarm: inactive
Date: Wed, 07 Oct 2026 05:00:30 GMT
Content-Length: 2
Content-Type: text/plain; charset=utf-8

OK
```

`_ping` is the cheapest request there is - a two-byte body - and it answers in headers what other endpoints need a JSON document for. `Api-Version` and `Server` are the daemon's version pair, `Ostype` says whether this engine runs Linux or Windows containers, `Builder-Version: 2` means BuildKit is the default builder, and `Swarm: inactive` is this node's swarm state. A health check that only needs liveness can read the status line; one that needs to know *what* it reached can read these without parsing a body.

It answers a `HEAD` too, which is the version a liveness probe wants - the headers with no body at all. What it does not answer is the wrong verb:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -I --unix-socket /var/run/docker.sock http://localhost/_ping
200
$ curl -s -o /dev/null -w '%{http_code}\n' -X POST --unix-socket /var/run/docker.sock http://localhost/_ping
404
```

`404`, not `405`. The API routes on method **and** path together, so a request with the right path and the wrong verb is a path that does not exist. Keep that in mind when a script's `404` looks like a missing container and is really a missing `-X POST`.

## Versions

Paths start with the API version, `/v1.56/…`. This daemon speaks every version from 1.40 to 1.56, so a script written against an older one keeps working after upgrades; a request without a version gets the newest. Outside that range:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock http://localhost/v1.99/version
{"message":"client version 1.99 is too new. Maximum supported API version is 1.56"}
$ curl -s --unix-socket /var/run/docker.sock http://localhost/v1.20/version
client version 1.20 is too old. Minimum supported API version is 1.40, please upgrade your client to a newer version
```

Look at those two answers again, because they are not the same shape. **Too new is JSON**, with a `message` field a script can read. **Too old is plain text** - no braces, no field - so `jq -r .message` on it prints nothing and a script that trusts the body to be JSON fails on the error rather than reporting it. The first rejection happens in the versioned router, the second before it, and the difference has never been tidied up.

Both ends of the supported range work, and so does a request with no version at all:

```console runnable
$ for v in v1.40 v1.56 ''; do
    curl -s --unix-socket /var/run/docker.sock "http://localhost/${v:+$v/}version" | jq -r .ApiVersion
  done
1.56
1.56
1.56
```

Note what that shows: an old version in the *path* does not make the daemon answer like an old daemon in every field - `ApiVersion` still reports what the daemon speaks. What a pinned version buys you is that the response's **structure** stays as that version defined it.

Pin the version in scripts, so a daemon upgrade cannot change what a response looks like. The CLI and the SDKs find a common version with the daemon by themselves; `DOCKER_API_VERSION` forces one for the CLI:

```console runnable
$ DOCKER_API_VERSION=1.41 docker version -f '{{.Client.APIVersion}} {{.Server.APIVersion}}'
1.41 1.56
$ DOCKER_API_VERSION=1.20 docker ps
Error response from daemon: client version 1.20 is too old. Minimum supported API version is 1.40, please upgrade your client to a newer version
```

The client reports the version it was told to speak, the server the version it speaks, and a value below the floor fails every command rather than falling back.

## A container's life through the API

`docker run` is four requests: create, start, then, attached, the logs and a wait. Create takes the container's configuration as JSON: the same fields `docker inspect` shows under `Config`, with `HostConfig` inside for what concerns the host, such as ports and mounts.

```console runnable
$ S=/var/run/docker.sock
$ curl -s -w '\n%{http_code}\n' --unix-socket $S -H 'Content-Type: application/json' \
    -d '{"Image":"alpine:3.22","Cmd":["sh","-c","echo hello; echo oops >&2"],"Labels":{"lab":"api"}}' \
    'http://localhost/v1.56/containers/create?name=greeter'
{"Id":"0d5461bd824a73b7de20a2313c20fda7511add4d8c6235bb81410ba30a578df7","Warnings":[]}
201
$ curl -s -o /dev/null -w '%{http_code}\n' --unix-socket $S -X POST http://localhost/v1.56/containers/greeter/start
204
$ curl -s --unix-socket $S -X POST http://localhost/v1.56/containers/greeter/wait
{"StatusCode":0}
$ curl -s -o /dev/null -w '%{http_code}\n' --unix-socket $S -X DELETE http://localhost/v1.56/containers/greeter
204
```

Four codes and one body. `201` for the thing that was made, with the **full** ID - 64 hex characters, which `docker ps` shortens to twelve - and a `Warnings` array that is usually empty and worth reading when it is not. `204` three times for requests that did something and have nothing to say about it. Only `wait` returns a body, because only `wait` has an answer.

Create does not pull, and it says so with a code as well as a message:

```console runnable
$ curl -s -w '\n%{http_code}\n' --unix-socket $S -H 'Content-Type: application/json' \
    -d '{"Image":"nosuch:9"}' 'http://localhost/v1.56/containers/create?name=ghostimg'
{"message":"No such image: nosuch:9"}
404
```

Pull first, with `POST /images/create`, below.

### What the API checks, and what it does not

Two requests that look equally wrong, measured:

```console runnable
$ curl -s -w '\n%{http_code}\n' --unix-socket $S -H 'Content-Type: application/json' \
    -d '{"Image":"alpine:3.22","Nonsense":true}' 'http://localhost/v1.56/containers/create?name=odd1'
{"Id":"b7199d407a10c8d622b6d2064181b1418c8c817f9ecd2f32e5f68ade91c858a0","Warnings":[]}
201
$ curl -s -w '\n%{http_code}\n' --unix-socket $S -H 'Content-Type: application/json' \
    -d '{"Image":"alpine:3.22","Cmd":"notalist"}' 'http://localhost/v1.56/containers/create?name=odd2'
{"message":"invalid JSON: json: cannot unmarshal string into Go struct field CreateRequest.Config.Cmd of type []string"}
400
```

**An unknown field is accepted and ignored.** `Nonsense` is not a field of a create request, and the container was created anyway, with a `201` and no warning. So is `hostconfig` instead of `HostConfig`, and `Entrypoint` spelled `EntryPoint`: a mis-capitalised or misremembered key does not fail, it silently does nothing - which is why a container created through the API sometimes comes up with no ports published and no error anywhere to explain it. Compare the request against the version's reference, or inspect the container and check that what you asked for is there.

**A known field of the wrong type is a `400`**, and the message names the Go struct field it could not fill: `CreateRequest.Config.Cmd of type []string`. That is the most useful error the API produces, because it tells you exactly which key you got wrong - but you only get it for keys the API knows.

And the body has to say it is JSON, which curl does not do by itself:

```console runnable
$ curl -s --unix-socket $S -d '{"Image":"alpine:3.22"}' 'http://localhost/v1.56/containers/create?name=nct'
{"message":"unsupported Content-Type header (application/x-www-form-urlencoded): must be 'application/json'"}
```

`curl -d` sets `application/x-www-form-urlencoded`. The `-H 'Content-Type: application/json'` in every example above is not decoration.

```diagram api-container-lifecycle
docker run as API requests: create returns an ID, start returns 204, wait blocks until the exit code, logs streams the output, and delete removes the container.
```

Responses use HTTP status codes, with a JSON `message` on errors:

| Code | Means | Example |
| --- | --- | --- |
| 200, 201, 204 | done | `201` with an ID from create, `204` with no body from start |
| 304 | nothing to do | starting a container that already runs |
| 400 | a bad request | `{"message":"invalid JSON: unexpected EOF"}` |
| 404 | no such object, **or no such route** | `{"message":"No such container: ghost"}`, `{"message":"page not found"}` |
| 409 | a conflict with the object's state | `cannot remove container "ev": container is running: stop the container before removing or force remove` |

Each of those is worth provoking once, so the shape of a failure is familiar before you meet it in a script. `ev` here is a running container:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X POST --unix-socket $S \
    http://localhost/v1.56/containers/ev/start
304
$ curl -s -X POST -H 'Content-Type: application/json' -d '{' --unix-socket $S \
    http://localhost/v1.56/containers/create
{"message":"invalid JSON: unexpected EOF"}
$ curl -s --unix-socket $S http://localhost/v1.56/containers/ghost/json
{"message":"No such container: ghost"}
$ curl -s -X DELETE --unix-socket $S http://localhost/v1.56/containers/ev
{"message":"cannot remove container \"ev\": container is running: stop the container before removing or force remove"}
$ curl -s -w '\n%{http_code}\n' --unix-socket $S -H 'Content-Type: application/json' \
    -d '{"Image":"alpine:3.22"}' 'http://localhost/v1.56/containers/create?name=greeter'
{"message":"Conflict. The container name \"/greeter\" is already in use by container \"0d5461bd824a…\". You have to remove (or rename) that container to be able to reuse that name."}
409
```

The `304` is the one to watch for: it has no body, so a script that only reads the response sees nothing wrong and a script that only checks for a 2xx sees a failure. Starting a container that is already running is not an error, and `docker start` exits 0 on it for the same reason.

`304` is also narrower than it sounds. It is for a container that is *already running*; a container that has exited and is started again really does start, with a `204`, and so does stopping one that is already stopped:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X POST --unix-socket $S http://localhost/v1.56/containers/greeter/start
204
$ curl -s -o /dev/null -w '%{http_code}\n' -X POST --unix-socket $S http://localhost/v1.56/containers/greeter/stop
204
$ curl -s -o /dev/null -w '%{http_code}\n' -X DELETE --unix-socket $S http://localhost/v1.56/containers/greeter
204
$ curl -s -o /dev/null -w '%{http_code}\n' -X DELETE --unix-socket $S http://localhost/v1.56/containers/greeter
404
```

There is no `405` anywhere in this API. Every wrong verb and every unknown path is a `404` with `{"message":"page not found"}`:

```console runnable
$ for m in PUT PATCH DELETE; do
    curl -s -o /dev/null -w "$m %{http_code}\n" -X $m --unix-socket $S http://localhost/v1.56/containers/json
  done
PUT 404
PATCH 404
DELETE 404
$ curl -s --unix-socket $S http://localhost/v1.56/containers/create
{"message":"page not found"}
```

So `404` carries three different meanings - no such object, no such route, wrong verb - and only the body tells them apart. A client that maps `404` to "it is gone" will report a missing container when the real fault is a typo in the path.

### A failure that answers 200

Not every failure is a status code. This one is a `200` with an error in the body - an exec that has already run, from *Exec is three requests* below - and it is the shape to watch for whenever an endpoint streams:

```console runnable
$ curl -s -w '\n%{http_code}\n' --unix-socket $S -H 'Content-Type: application/json' \
    -d '{"Detach":false}' "http://localhost/v1.56/exec/$EID/start"
_exec command c493baba0d5b… has already run
200
```

By the time the daemon discovers the problem it has already answered and begun streaming, and HTTP has no way to take a status line back. The same is true of `POST /build` and `POST /images/create`: they answer `200`, then put the error in the stream. **For any streaming endpoint, parse the body - the status code cannot tell you whether the work succeeded.**

## Listing, with filters

`GET /containers/json` is `docker ps`, and `all=1` is `-a`. Filters are a URL-encoded JSON object whose values are lists, which curl's `-G --data-urlencode` builds for you:

The container made above is still here, exited, and labelled - so it is something to find:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -G \
    --data-urlencode all=1 --data-urlencode 'filters={"label":["lab=api"]}' \
    http://localhost/v1.56/containers/json | jq -r '.[] | .Names[0] + " " + .State'
/greeter exited
```

## Logs come in frames

A container without a TTY has two output streams, and the API sends both down one connection, in **frames**. Each frame starts with 8 bytes: the stream (1 for stdout, 2 for stderr), three zeros, and the payload's length as a 32-bit big-endian number.

```console runnable
$ curl -s --unix-socket $S 'http://localhost/v1.56/containers/greeter/logs?stdout=1&stderr=1' | od -c
0000000 001  \0  \0  \0  \0  \0  \0 006   h   e   l   l   o  \n 002  \0
0000020  \0  \0  \0  \0  \0 005   o   o   p   s  \n
0000033
```

Read the first frame off the front: `001` is the stream, stdout; the next three bytes are padding; then `\0 \0 \0 006` is the length, 6, as a big-endian 32-bit number; then six bytes, `hello\n`. The next frame begins immediately with `002`, stderr, and a length of 5 for `oops\n`. `od`'s last line is just the total byte count. A container started with a TTY has one stream and no frames.

### More than one frame, which is where it gets interesting

Two lines on each stream, written alternately - `echo line 1; echo "err 1" >&2; echo line 2; echo "err 2" >&2`:

```console runnable
$ curl -s --unix-socket $S 'http://localhost/v1.56/containers/noisy/logs?stdout=1&stderr=1' | od -c
0000000 001  \0  \0  \0  \0  \0  \0  \a   l   i   n   e       1  \n 002
0000020  \0  \0  \0  \0  \0  \0 006   e   r   r       1  \n 002  \0  \0
0000040  \0  \0  \0  \0 006   e   r   r       2  \n 001  \0  \0  \0  \0
0000060  \0  \0  \a   l   i   n   e       2  \n
```

Four frames, and **not in the order they were written**: `line 1`, `err 1`, `err 2`, `line 2`. Add `timestamps=1` and the real order is legible, because each payload then starts with the nanosecond the daemon recorded:

```console runnable
$ ... 'logs?stdout=1&stderr=1&timestamps=1' | <a reader that honours the lengths>
stream=1  2026-10-08T15:18:39.836089133Z line 1
stream=2  2026-10-08T15:18:39.836097758Z err 1
stream=2  2026-10-08T15:18:39.836102216Z err 2
stream=1  2026-10-08T15:18:39.836099133Z line 2
```

`line 2` was written at `…099133`, before `err 2` at `…102216`, and arrived after it. The reader drains the two streams in turn rather than merging them by timestamp, so **ordering holds within a stream and not across them**. With three writes to each, the same container returned all three stderr frames first and all three stdout frames after. `docker logs` inherits exactly this order, because it is reading exactly this stream:

```console runnable
$ docker logs noisy
line 1
err 1
err 2
line 2
$ docker logs noisy 2>/dev/null
line 1
line 2
$ docker logs noisy 1>/dev/null
err 1
err 2
```

The CLI's job is the demultiplexing: frame by frame it writes stream 1 to its own stdout and stream 2 to its own stderr, which is why those two redirections split the output cleanly. If you need to know what happened in what order **between** the streams, read the timestamps; do not trust the sequence.

### Reading the frames yourself

Ask for one stream with `stdout=1` or `stderr=1` and the frames are still there. For a single short line `tail -c +9` skips the header - but only for a single line, and this is what it does to two:

```console runnable
$ curl -s --unix-socket $S 'http://localhost/v1.56/containers/noisy/logs?stdout=1' | tail -c +9 | od -c
0000000   l   i   n   e       1  \n 001  \0  \0  \0  \0  \0  \0  \a   l
0000020   i   n   e       2  \n
```

The first header is gone and the second is still in the middle of the text, where a terminal shows nothing at all and a comparison against `line 1\nline 2\n` fails on eight invisible bytes. That is the bug behind "my log output has mysterious whitespace".

Anything longer than one line needs a loop that reads each header's length - eight bytes, then that many bytes, then the next header:

```python
import struct, sys

d = sys.stdin.buffer.read()
i = 0
while i < len(d):
    stream, n = d[i], struct.unpack(">I", d[i + 4:i + 8])[0]
    print("stream=%d len=%-3d %r" % (stream, n, d[i + 8:i + 8 + n].decode()))
    i += 8 + n
```

```console
stream=1 len=7   'line 1\n'
stream=2 len=6   'err 1\n'
stream=2 len=6   'err 2\n'
stream=1 len=7   'line 2\n'
```

Which is what the SDKs and `docker logs` do for you. A payload is not guaranteed to be a whole line, either - it is whatever the container wrote in one go - so a reader that needs lines joins the payloads of a stream and splits on newlines afterwards.

With a TTY there is no multiplexing to undo, and no headers:

```console runnable
$ docker run -t --name tty1 alpine:3.22 sh -c 'echo tty-line'
$ curl -s --unix-socket $S 'http://localhost/v1.56/containers/tty1/logs?stdout=1' | od -c
0000000   t   t   y   -   l   i   n   e  \r  \n
0000012
```

Raw bytes - and `\r\n`, because a pty translates a newline on the way out. A TTY makes the stream easy to read and throws away the distinction between the two streams: everything the container wrote arrives as one byte stream, so a container run with `-t` cannot have its error output separated from its output afterwards, by you or by anyone.

```diagram log-stream-frame
Each frame is an 8-byte header, the stream number, three zero bytes and a big-endian length, followed by that many bytes of output.
```

```quiz
id: frame-header
question: "A log frame starts with the bytes `01 00 00 00 00 00 01 00`. What follows?"
options:
  - text: "256 bytes of the container's standard output"
    correct: true
  - text: "1 byte of standard error"
    why: "The first byte is the stream: 1 is stdout. The length is the last four bytes, big-endian: 0x00000100."
  - text: "256 bytes of standard error"
    why: "Stream 2 would be stderr; this frame's first byte is 1."
explain: "Byte 0 is the stream, bytes 4 to 7 the length."
```

## Exec is three requests

`docker exec` is not one call. The exec is **created** against the container, **started** on its own connection, and its result is read from a **third** endpoint - because by the time the output stops streaming, the status line has long since been sent.

```console runnable
$ EID=$(curl -s --unix-socket $S -H 'Content-Type: application/json' \
    -d '{"Cmd":["sh","-c","echo in-exec; exit 7"],"AttachStdout":true,"AttachStderr":true}' \
    http://localhost/v1.56/containers/ex1/exec | jq -r .Id)
$ echo $EID
c493baba0d5bb32ec96332a97510fcc3a105e0c20f31f8056e614e0b2e447326
$ curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Detach":false,"Tty":false}' \
    "http://localhost/v1.56/exec/$EID/start" | od -c
0000000 001  \0  \0  \0  \0  \0  \0  \b   i   n   -   e   x   e   c  \n
0000020
$ curl -s --unix-socket $S "http://localhost/v1.56/exec/$EID/json" | jq -c '{Running, ExitCode}'
{"Running":false,"ExitCode":7}
```

Three things to take from that. The output of `/exec/<id>/start` comes back **in the same frames as logs**, so everything above applies - including that `AttachStderr` without a parser gives you headers in your text. The exit code is **not** in that response and not in a status code; it is in `GET /exec/<id>/json`, read after the stream ends, and a script that forgets this reports success for a command that exited 7. And an exec id is single-use: starting it twice is the `200`-with-an-error above.

That three-step shape is why `docker exec` has an exit status at all, and why a hand-written health check built on the API usually has a bug in it - the missing third request.

## Stats, and why `docker stats` samples twice

`GET /containers/<id>/stats` streams a JSON object about once a second. `stream=false` returns one and closes:

```console runnable
$ curl -s --unix-socket $S 'http://localhost/v1.56/containers/st1/stats?stream=false' | jq -r 'keys | join(", ")'
blkio_stats, cpu_stats, id, memory_stats, name, networks, num_procs, os_type, pids_stats, precpu_stats, preread, read, storage_stats
$ ... | jq -c '{cpu: .cpu_stats.cpu_usage.total_usage, sys: .cpu_stats.system_cpu_usage, cpus: .cpu_stats.online_cpus, mem: .memory_stats.usage, limit: .memory_stats.limit, pids: .pids_stats.current}'
{"cpu":14161000,"sys":1987951600000000,"cpus":4,"mem":532480,"limit":2068389888,"pids":1}
```

Every figure there is a **counter in nanoseconds or bytes**, not a rate. There is no percentage anywhere in the response, and that is what `precpu_stats` and `preread` are for: the previous sample, so a client can divide the change in `cpu_usage.total_usage` by the change in `system_cpu_usage`, multiply by `online_cpus`, and arrive at the number `docker stats` prints. Two samples, one subtraction - done in the client, never by the daemon.

Which makes `one-shot=true` exactly as useful, and as limited, as its name:

```console runnable
$ curl -s --unix-socket $S 'http://localhost/v1.56/containers/st1/stats?stream=false&one-shot=true' \
    | jq -c '{precpu: .precpu_stats.cpu_usage.total_usage, precpu_sys: .precpu_stats.system_cpu_usage}'
{"precpu":0,"precpu_sys":null}
```

Zero and null: there is no baseline, so there is nothing to subtract and no CPU percentage to be had. `stream=false` on its own waits for a second sample before answering - about a second of latency, in exchange for a usable `precpu_stats`. `one-shot=true` answers at once and is for memory, pids and network counters only. A monitoring script that polls `one-shot=true` every ten seconds and reports 0% CPU forever is making this mistake.

## Pulling through the API

`POST /images/create` is `docker pull`, and the image reference goes in the query string - so the `/` and `:` in it have to be encoded, `%2F` and `%3A`. It streams JSON lines as it works:

```console runnable
$ curl -s --unix-socket $S -X POST \
    'http://localhost/v1.56/images/create?fromImage=127.0.0.1%3A5000%2Flab%2Falpine&tag=1'
{"status":"Pulling from lab/alpine","id":"1"}
{"status":"Digest: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f"}
{"status":"Status: Downloaded newer image for 127.0.0.1:5000/lab/alpine:1"}
```

Three lines here, because every layer was already in the store; a real download adds a `{"status":"Downloading","progressDetail":{"current":…,"total":…},"id":"af820adcc158"}` per layer per update, which is what draws the progress bars in `docker pull`. The connection stays open until the pull finishes, so a client that wants progress reads lines as they arrive rather than waiting for the body.

The failure is worth seeing too, because this endpoint has it both ways:

```console runnable
$ curl -s -w '\n%{http_code}\n' --unix-socket $S -X POST \
    'http://localhost/v1.56/images/create?fromImage=127.0.0.1%3A5000%2Fno%2Fsuch&tag=1'
{"message":"failed to resolve reference \"127.0.0.1:5000/no/such:1\": 127.0.0.1:5000/no/such:1: not found"}
404
```

A reference that cannot be resolved fails **before** the stream starts, so it gets a real `404`. One that fails partway - a layer that will not download, a registry that stops answering - gets a `200` and an `{"errorDetail":…}` line in the stream, like the exec above. Handle both.

## What the daemon says about itself

Two endpoints answer the questions a dashboard asks, and both are one request where the CLI shows a screenful:

```console runnable
$ curl -s --unix-socket $S http://localhost/v1.56/info \
    | jq -c '{ServerVersion, Driver, CgroupVersion, NCPU, MemTotal, Containers, ContainersRunning, Images}'
{"ServerVersion":"29.8.1","Driver":"overlayfs","CgroupVersion":"2","NCPU":4,"MemTotal":2068389888,"Containers":4,"ContainersRunning":2,"Images":3}
$ curl -s --unix-socket $S http://localhost/v1.56/system/df \
    | jq -c '{Images: (.Images|length), LayersSize, Containers: (.Containers|length), Volumes: (.Volumes|length), BuildCache: (.BuildCache|length)}'
{"Images":3,"LayersSize":154137513,"Containers":4,"Volumes":1,"BuildCache":0}
```

`/info` is `docker info` and `/system/df` is `docker system df`, both as structured data rather than a table to parse. `system/df` walks the whole store, so it is slow on a busy host and worth caching rather than polling; `/info` is cheap. Neither needs a container to exist, which makes `/info` the request to use when a tool wants to know what kind of engine it is talking to - `Driver`, `CgroupVersion` and `ServerVersion` all in one place.

## Events

`GET /events` is `docker events`: a stream of JSON objects, one per line, for every create, start, die, pull and more. It stays open unless you give `until`:

```console runnable
$ curl -s --unix-socket $S -G --data-urlencode "since=$since" --data-urlencode "until=$(date +%s)" \
    --data-urlencode 'filters={"type":["container"]}' http://localhost/v1.56/events | jq -r '.Action + " " + .Actor.Attributes.name'
create ev
attach ev
start ev
die ev
destroy ev
```

Five events for one `docker run --rm alpine:3.22 true`, and the useful detail is in the objects rather than the names. `jq -c` on the `die`:

```console runnable
$ ... --data-urlencode 'filters={"type":["container"],"event":["die"]}' .../events | jq -c '{Type, Action, from, Actor}'
{"Type":"container","Action":"die","from":null,"Actor":{"ID":"75cd47bafaf0…","Attributes":{"name":"evx","image":"alpine:3.22","exitCode":"0"}}}
```

- **`exitCode` is an attribute of the `die` event**, as a string, which is how a watcher learns a container's result without a `wait` of its own.
- **`from` is `null`.** It held the image name in old versions and is now empty; the image is `Actor.Attributes.image`. An old script reading `.from` gets nothing and no error.
- **`timeNano`** is on every event, which is what to sort by - `time`, in whole seconds, ties constantly.

Filters compose, and the daemon checks them. A key it does not know, or a value that is not JSON, is a `400` rather than a quietly empty result:

```console runnable
$ curl -s -G --data-urlencode 'filters={"nope":["x"]}' -w '\n%{http_code}\n' --unix-socket $S \
    http://localhost/v1.56/containers/json
{"message":"invalid filter 'nope'"}
400
$ curl -s -G --data-urlencode 'filters=label=lab' -w '\n%{http_code}\n' --unix-socket $S \
    http://localhost/v1.56/containers/json
{"message":"invalid filter"}
400
```

That second one is the mistake to know: `filters` takes a **JSON object whose values are lists**, not the `key=value` string the CLI's `--filter` takes. Passing the CLI's syntax to the API is a `400` with four words of explanation.

Monitoring tools and reverse proxies such as Traefik follow this stream to learn about containers as they come and go.

```command
id: api-list-running
question: "With curl over /var/run/docker.sock, list the running containers through API version 1.56."
accept:
  - curl --unix-socket /var/run/docker.sock http://localhost/v1.56/containers/json
  - curl -s --unix-socket /var/run/docker.sock http://localhost/v1.56/containers/json
  - curl --unix-socket /var/run/docker.sock localhost/v1.56/containers/json
pattern: '^curl( -s)? --unix-socket /var/run/docker\.sock (http://)?[a-z0-9.]+/v1\.56/containers/json$'
placeholder: curl …
```

## Practice

```task
id: api-web
title: A web server made with curl
goal: |
  Through the API with curl, not the docker command, create and start **api-web** from `nginx:alpine`, with the label **made-by=curl**, publishing its port 80 on port **8081** of the node. The image is already pulled.
hints:
  - "Ports go in `HostConfig.PortBindings`: `{\"80/tcp\": [{\"HostPort\": \"8081\"}]}`."
  - "Create with `?name=api-web`, then `POST /containers/api-web/start`."
setup: |
  mkdir -p /home/learner/lab/api
  docker rm -f api-web >/dev/null 2>&1
  docker pull -q nginx:alpine >/dev/null
checks:
  - name: api-web runs with the label made-by=curl
    run: docker inspect -f '{{index .Config.Labels "made-by"}} {{.State.Running}}' api-web
    expect: curl true
  - name: Port 8081 answers with nginx
    run: curl -s --max-time 3 localhost:8081 | grep -o '<title>.*</title>'
    expect: <title>Welcome to nginx!</title>
    within: 6
solution: |
  curl -s --unix-socket /var/run/docker.sock -H 'Content-Type: application/json' \
    -d '{"Image":"nginx:alpine","Labels":{"made-by":"curl"},"HostConfig":{"PortBindings":{"80/tcp":[{"HostPort":"8081"}]}}}' \
    'http://localhost/v1.56/containers/create?name=api-web'
  curl -s --unix-socket /var/run/docker.sock -X POST http://localhost/v1.56/containers/api-web/start
```

```task
id: api-job
title: Run a job and collect its result
goal: |
  Container **job** exists but has not run. Through the API, start it and wait for it, then write its exit code to `~/lab/api/exit.txt` and only what it printed on **standard error**, without the frame header, to `~/lab/api/stderr.txt`.
hints:
  - "`POST /containers/job/start`, then `POST /containers/job/wait` returns `{\"StatusCode\": …}`."
  - "`GET /containers/job/logs?stderr=1` gives one short frame; `tail -c +9` drops its 8-byte header."
setup: |
  mkdir -p /home/learner/lab/api
  rm -f /home/learner/lab/api/exit.txt /home/learner/lab/api/stderr.txt
  docker rm -f job >/dev/null 2>&1
  docker create --name job alpine sh -c 'echo working; echo "disk full" >&2; exit 4' >/dev/null
checks:
  - name: job ran and exited with 4
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' job
    expect: exited 4
  - name: exit.txt has the exit code
    run: cat /home/learner/lab/api/exit.txt
    expect: "4"
  - name: stderr.txt has only standard error, without a header
    run: cat /home/learner/lab/api/stderr.txt
    expect: disk full
solution: |
  S=/var/run/docker.sock
  curl -s --unix-socket $S -X POST http://localhost/v1.56/containers/job/start
  curl -s --unix-socket $S -X POST http://localhost/v1.56/containers/job/wait | jq -r .StatusCode > /home/learner/lab/api/exit.txt
  curl -s --unix-socket $S 'http://localhost/v1.56/containers/job/logs?stderr=1' | tail -c +9 > /home/learner/lab/api/stderr.txt
```

```mistakes Common mistakes
- **Unversioned paths in scripts.** They get the newest API, whose responses can change after an upgrade; put `/v1.56/` in the path.
- **Expecting create to pull.** It fails with `No such image`; pull with `POST /images/create` first.
- **Treating log output as plain text.** Without a TTY it comes in frames with binary headers; parse them, or use an SDK.
- **Exposing the API to a web page or a container.** Whatever can reach the socket controls the host, as [[security]] explains.
- **Forgetting `-H 'Content-Type: application/json'`.** `curl -d` sends form encoding, and the API answers `unsupported Content-Type header`.
- **Trusting a `201` to mean the request was understood.** An unknown or mis-capitalised field is accepted and ignored, so a container can be created with none of the `HostConfig` you thought you sent. A field of the wrong *type* is a `400` that names it.
- **Mapping `404` to "it is gone".** The API answers `404` for a missing object, an unknown path and a wrong verb alike; only the body - `page not found` or `No such container` - distinguishes them. There is no `405`.
- **Checking only the status code of a streaming endpoint.** `/exec/<id>/start`, `/images/create` and `/build` answer `200` and then report the failure in the body.
- **Reading an exec's result from its `start` response.** The exit code is only in `GET /exec/<id>/json`, after the stream ends.
- **Assuming the two log streams arrive in write order.** Ordering holds within a stream, not across them; `timestamps=1` shows the real order, and `docker logs` has the same limitation.
- **`tail -c +9` on more than one frame.** It strips the first header and leaves the rest embedded in the text as invisible bytes.
- **Polling `stats?one-shot=true` for CPU.** There is no `precpu_stats` baseline, so the percentage is always zero. Use `stream=false`, which waits for a second sample.
- **Passing the CLI's `--filter` syntax to the API.** `filters` is a JSON object of lists; `label=lab` is a `400`.
```
