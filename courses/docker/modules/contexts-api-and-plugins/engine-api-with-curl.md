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
Docker-Experimental: false
Ostype: linux
Server: Docker/29.8.1 (linux)

OK
```

## Versions

Paths start with the API version, `/v1.56/…`. This daemon speaks every version from 1.40 to 1.56, so a script written against an older one keeps working after upgrades; a request without a version gets the newest. Outside that range:

```console
$ curl -s --unix-socket /var/run/docker.sock http://localhost/v1.99/version
{"message":"client version 1.99 is too new. Maximum supported API version is 1.56"}
$ curl -s --unix-socket /var/run/docker.sock http://localhost/v1.20/version
client version 1.20 is too old. Minimum supported API version is 1.40, please upgrade your client to a newer version
```

Pin the version in scripts, so a daemon upgrade cannot change what a response looks like. The CLI and the SDKs find a common version with the daemon by themselves; `DOCKER_API_VERSION=1.50` forces one for the CLI.

## Listing, with filters

`GET /containers/json` is `docker ps`, and `all=1` is `-a`. Filters are a URL-encoded JSON object whose values are lists, which curl's `-G --data-urlencode` builds for you:

```console
$ curl -s --unix-socket /var/run/docker.sock -G \
    --data-urlencode all=1 --data-urlencode 'filters={"label":["lab=api"]}' \
    http://localhost/v1.56/containers/json | jq -r '.[] | .Names[0] + " " + .State'
/greeter exited
```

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
| 409 | a conflict with the object's state | `cannot remove container "box": container is running: stop the container before removing or force remove` |

## Logs come in frames

A container without a TTY has two output streams, and the API sends both down one connection, in **frames**. Each frame starts with 8 bytes: the stream (1 for stdout, 2 for stderr), three zeros, and the payload's length as a 32-bit big-endian number.

```console
$ curl -s --unix-socket $S 'http://localhost/v1.56/containers/greeter/logs?stdout=1&stderr=1' | od -c | head -3
0000000 002  \0  \0  \0  \0  \0  \0 005   o   o   p   s  \n 001  \0  \0
0000020  \0  \0  \0  \0 006   h   e   l   l   o  \n
```

That is a stderr frame of 5 bytes, `oops\n`, then a stdout frame of 6. Ask for one stream with `stdout=1` or `stderr=1`; the frames are still there, and for a single short line `tail -c +9` skips the header. Anything longer needs a loop that reads each header's length, which is exactly what the SDKs and `docker logs` do for you. A container started with a TTY has one stream and no frames.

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
