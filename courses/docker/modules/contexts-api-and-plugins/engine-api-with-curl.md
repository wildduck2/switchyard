---
id: engine-api-with-curl
title: The Engine API with curl
summary: "Every docker command is an HTTP request to the daemon's REST API, and anything that can speak HTTP over a Unix socket can make the same requests. Learn to call the API with curl: its versions, listing with filters, creating, starting and waiting for a container, reading its logs in the API's stream format, following events, and reading its errors."
minutes: 15
objectives:
  - Call the Engine API over the Unix socket with curl, and choose an API version
  - Create, start, wait for and remove a container through the API
  - Read container logs in the multiplexed stream format, and follow events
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

```console
$ curl -s --unix-socket /var/run/docker.sock http://localhost/version | jq -c '{Version, ApiVersion, MinAPIVersion}'
{"Version":"29.8.1","ApiVersion":"1.56","MinAPIVersion":"1.40"}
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

## Versions

Paths start with the API version, `/v1.56/…`. This daemon speaks every version from 1.40 to 1.56, so a script written against an older one keeps working after upgrades; a request without a version gets the newest. Outside that range:

```console
$ curl -s --unix-socket /var/run/docker.sock http://localhost/v1.99/version
{"message":"client version 1.99 is too new. Maximum supported API version is 1.56"}
$ curl -s --unix-socket /var/run/docker.sock http://localhost/v1.20/version
client version 1.20 is too old. Minimum supported API version is 1.40, please upgrade your client to a newer version
```

Pin the version in scripts, so a daemon upgrade cannot change what a response looks like. The CLI and the SDKs find a common version with the daemon by themselves; `DOCKER_API_VERSION=1.50` forces one for the CLI.

## A container's life through the API

`docker run` is four requests: create, start, then, attached, the logs and a wait. Create takes the container's configuration as JSON: the same fields `docker inspect` shows under `Config`, with `HostConfig` inside for what concerns the host, such as ports and mounts.

```console
$ S=/var/run/docker.sock
$ curl -s --unix-socket $S -H 'Content-Type: application/json' \
    -d '{"Image":"alpine","Cmd":["sh","-c","echo hello; echo oops >&2"],"Labels":{"lab":"api"}}' \
    'http://localhost/v1.56/containers/create?name=greeter'
{"Id":"930065a2b002…","Warnings":[]}
$ curl -s -o /dev/null -w '%{http_code}\n' --unix-socket $S -X POST http://localhost/v1.56/containers/greeter/start
204
$ curl -s --unix-socket $S -X POST http://localhost/v1.56/containers/greeter/wait
{"StatusCode":0}
```

Create does not pull. `No such image` means you pull first, with `POST /images/create?fromImage=alpine&tag=3.22`, which streams its progress as JSON lines.

```diagram api-container-lifecycle
docker run as API requests: create returns an ID, start returns 204, wait blocks until the exit code, logs streams the output, and delete removes the container.
```

Responses use HTTP status codes, with a JSON `message` on errors:

| Code | Means | Example |
| --- | --- | --- |
| 200, 201, 204 | done | `201` with an ID from create, `204` with no body from start |
| 304 | nothing to do | starting a container that already runs |
| 400 | a bad request | `{"message":"invalid JSON: unexpected EOF"}` |
| 404 | no such object | `{"message":"No such container: ghost"}` |
| 409 | a conflict with the object's state | `cannot remove container "ev": container is running: stop the container before removing or force remove` |

Each of those is worth provoking once, so the shape of a failure is familiar before you meet it in a script:

```console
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
```

The `304` is the one to watch for: it has no body, so a script that only reads the response sees nothing wrong and a script that only checks for a 2xx sees a failure. Starting a container that is already running is not an error, and `docker start` exits 0 on it for the same reason.

## Listing, with filters

`GET /containers/json` is `docker ps`, and `all=1` is `-a`. Filters are a URL-encoded JSON object whose values are lists, which curl's `-G --data-urlencode` builds for you:

The container made above is still here, exited, and labelled - so it is something to find:

```console
$ curl -s --unix-socket /var/run/docker.sock -G \
    --data-urlencode all=1 --data-urlencode 'filters={"label":["lab=api"]}' \
    http://localhost/v1.56/containers/json | jq -r '.[] | .Names[0] + " " + .State'
/greeter exited
```

## Logs come in frames

A container without a TTY has two output streams, and the API sends both down one connection, in **frames**. Each frame starts with 8 bytes: the stream (1 for stdout, 2 for stderr), three zeros, and the payload's length as a 32-bit big-endian number.

```console
$ curl -s --unix-socket $S 'http://localhost/v1.56/containers/greeter/logs?stdout=1&stderr=1' | od -c
0000000 001  \0  \0  \0  \0  \0  \0 006   h   e   l   l   o  \n 002  \0
0000020  \0  \0  \0  \0  \0 005   o   o   p   s  \n
0000033
```

Read the first frame off the front: `001` is the stream, stdout; the next three bytes are padding; then `\0 \0 \0 006` is the length, 6, as a big-endian 32-bit number; then six bytes, `hello\n`. The next frame begins immediately with `002`, stderr, and a length of 5 for `oops\n`. The two frames are interleaved in the order the container wrote them, not grouped by stream, and `od`'s last line is just the total byte count. Ask for one stream with `stdout=1` or `stderr=1`; the frames are still there, and for a single short line `tail -c +9` skips the header. Anything longer needs a loop that reads each header's length, which is exactly what the SDKs and `docker logs` do for you. A container started with a TTY has one stream and no frames.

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

## Events

`GET /events` is `docker events`: a stream of JSON objects, one per line, for every create, start, die, pull and more. It stays open unless you give `until`:

```console
$ curl -s --unix-socket $S -G --data-urlencode "since=$since" --data-urlencode "until=$(date +%s)" \
    --data-urlencode 'filters={"type":["container"]}' http://localhost/v1.56/events | jq -r '.Action + " " + .Actor.Attributes.name'
create ev
attach ev
start ev
die ev
destroy ev
```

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
  mkdir -p /root/lab/api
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
  Container **job** exists but has not run. Through the API, start it and wait for it, then write its exit code to `/root/lab/api/exit.txt` and only what it printed on **standard error**, without the frame header, to `/root/lab/api/stderr.txt`.
hints:
  - "`POST /containers/job/start`, then `POST /containers/job/wait` returns `{\"StatusCode\": …}`."
  - "`GET /containers/job/logs?stderr=1` gives one short frame; `tail -c +9` drops its 8-byte header."
setup: |
  mkdir -p /root/lab/api
  rm -f /root/lab/api/exit.txt /root/lab/api/stderr.txt
  docker rm -f job >/dev/null 2>&1
  docker create --name job alpine sh -c 'echo working; echo "disk full" >&2; exit 4' >/dev/null
checks:
  - name: job ran and exited with 4
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' job
    expect: exited 4
  - name: exit.txt has the exit code
    run: cat /root/lab/api/exit.txt
    expect: "4"
  - name: stderr.txt has only standard error, without a header
    run: cat /root/lab/api/stderr.txt
    expect: disk full
solution: |
  S=/var/run/docker.sock
  curl -s --unix-socket $S -X POST http://localhost/v1.56/containers/job/start
  curl -s --unix-socket $S -X POST http://localhost/v1.56/containers/job/wait | jq -r .StatusCode > /root/lab/api/exit.txt
  curl -s --unix-socket $S 'http://localhost/v1.56/containers/job/logs?stderr=1' | tail -c +9 > /root/lab/api/stderr.txt
```

```mistakes Common mistakes
- **Unversioned paths in scripts.** They get the newest API, whose responses can change after an upgrade; put `/v1.56/` in the path.
- **Expecting create to pull.** It fails with `No such image`; pull with `POST /images/create` first.
- **Treating log output as plain text.** Without a TTY it comes in frames with binary headers; parse them, or use an SDK.
- **Exposing the API to a web page or a container.** Whatever can reach the socket controls the host, as [[security]] explains.
```
