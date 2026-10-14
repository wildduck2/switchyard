---
id: sdks
title: Scripting Docker with the SDKs
summary: "curl shows how the API works, but a real tool wants objects, errors and streams handled for it. This lesson runs Docker's Python SDK with real output: connecting and agreeing on an API version, running containers in the foreground and in the background, the cached `status` that `reload()` refreshes, logs, listing with filters, the low-level client, streams of logs and events, `exec_run`, the exception classes (and the `NotFound` that `run` raises where its documentation promises `ImageNotFound`), pinned API versions, other engines over SSH, and contexts. Then it reads the Go SDK the CLI is built on, and the Compose SDK, with the names that the Compose SDK page gets wrong for Compose 5.5.1 checked against the source."
minutes: 35
objectives:
  - Connect the Python SDK to the local engine, to another engine over SSH, and to the CLI's current context, and choose an API version
  - Run, list, filter, stream and remove containers from Python, with both the high-level and the low-level client
  - Catch the SDK's exceptions by class, and know which one each failure raises
  - Read a Go program that uses the Engine SDK, and one that uses the Compose SDK with its options and event processors
sources:
  - title: Develop with Docker Engine SDKs
    url: https://docs.docker.com/reference/api/engine/sdk/
  - title: Engine SDK examples
    url: https://docs.docker.com/reference/api/engine/sdk/examples/
  - title: Using the Compose SDK
    url: https://docs.docker.com/compose/compose-sdk/
resources:
  - title: Docker SDK for Python
    url: https://docker-py.readthedocs.io/en/stable/
    kind: reference
    note: "The high-level client, its models and the low-level APIClient."
  - title: "Go: github.com/moby/moby/client"
    url: https://pkg.go.dev/github.com/moby/moby/client
    kind: reference
    note: "The Go client's functions and options."
  - title: "docker/compose: cmd/display"
    url: https://github.com/docker/compose/tree/main/cmd/display
    kind: reference
    note: "The Compose SDK's event processors: Full, Plain, JSON and Quiet."
---

## Why an SDK

A shell script that parses `docker` output breaks when a column moves, and curl leaves stream frames, events and error codes to you. The SDKs speak the API and hand you objects:

| Language | Package | Kept by |
| --- | --- | --- |
| Go | `github.com/moby/moby/client` | Docker; the CLI, Compose and buildx use it |
| Go, for Compose projects | `github.com/docker/compose/v5` | Docker; the `docker compose` plugin is built on it |
| Python | `docker` on PyPI | Docker |
| C#, Java, Node.js, Ruby, Rust and more | community libraries | their authors, listed in the docs |

Your nodes have the Python SDK installed; elsewhere, `pip install docker`. All the scripts below are in `~/lab/sdk` on node1.

## The Python SDK

### Connecting

```console runnable
$ cat hello.py
import docker

client = docker.from_env()
print(client.api.base_url)
print(client.api.api_version)
v = client.version()
print(v["ApiVersion"], v["Version"], v["MinAPIVersion"])
print(client.containers.run("alpine:3.22", ["echo", "hello", "world"], remove=True))
$ python3 hello.py
http+docker://localhost
1.56
1.56 29.8.1 1.40
b'hello world\n'
```

- `docker.from_env()` connects the way the CLI does without a context. (from the SDK's docstring) "The environment variables used are the same as those used by the Docker command-line client": `DOCKER_HOST`, `DOCKER_TLS_VERIFY` and `DOCKER_CERT_PATH`. None is set here, so it used the local socket, which the low-level client calls `http+docker://localhost`.
- `api_version` is `1.56`: the default `version="auto"` asked the daemon and took its version.
- `client.version()` is `GET /version`: the daemon's API version, the Engine's version (`29.8.1`) and the oldest API version it still accepts (`MinAPIVersion`, `1.40`).
- `containers.run()` without `detach` waits for the container, returns its output as **bytes** (`b'…'`), and `remove=True` deletes it, like `docker run --rm`.

### A container in the background

```console runnable
$ cat detach.py
import docker

client = docker.from_env()
c = client.containers.run("alpine:3.22", ["sh", "-c", "echo out; echo err >&2; exit 3"], detach=True, name="sdk-job")
print(type(c).__name__, c.name, c.short_id, c.status)
print(c.wait())
print(c.status)
c.reload()
print(c.status, c.attrs["State"]["ExitCode"])
print(c.logs())
print(c.logs(stdout=False, stderr=True))
c.remove()
$ python3 detach.py
Container sdk-job 57a320709e71 created
{'StatusCode': 3}
created
exited 3
b'out\nerr\n'
b'err\n'
```

- With `detach=True`, `run()` returns a `Container` object at once. `short_id` is the first 12 characters of the ID.
- `status` said `created` twice, before and after the container had exited. A model's attributes are a copy of `docker inspect` taken when the object was made; nothing updates them. `reload()` fetches them again: `exited`, with exit code 3.
- `wait()` blocks until the container stops and returns the API's answer, `{'StatusCode': 3}`.
- `logs()` returns both streams by default, in the order they were written. `stdout=False, stderr=True` keeps only `err`: the SDK has already split the stream frames that curl showed as raw headers.

### Lists and filters

```console runnable
$ cat listing.py
import docker

client = docker.from_env()
for name, code in [("nightly-a", 0), ("nightly-b", 3)]:
    client.containers.run("alpine:3.22", ["sh", "-c", f"exit {code}"], name=name, labels={"job": "nightly"}, detach=True).wait()
client.containers.run("alpine:3.22", ["sleep", "60"], name="nightly-live", labels={"job": "nightly"}, detach=True)

print([c.name for c in client.containers.list()])
for c in client.containers.list(all=True, filters={"label": "job=nightly", "status": "exited"}):
    print(c.name, c.status, c.attrs["State"]["ExitCode"], c.labels)
print(sorted(client.containers.get("nightly-a").attrs)[:6])
print(client.containers.get("nightly-a").image.tags)
$ python3 listing.py
['nightly-live']
nightly-b exited 3 {'job': 'nightly'}
nightly-a exited 0 {'job': 'nightly'}
['AppArmorProfile', 'Args', 'Config', 'Created', 'Driver', 'ExecIDs']
['alpine:3.22']
```

- `list()` shows running containers only, like `docker ps`. `all=True` adds the others.
- `filters` takes the same filters as the API and `docker ps --filter`, as a dictionary: here `label` and `status` together, which must both match.
- `labels` is a dictionary. `attrs` is the full `docker inspect` of the container (its first six keys, sorted, are printed).
- `image` is an `Image` model, loaded on access: `tags` gives its names.

### Errors

The SDK raises exceptions, each carrying the API's status code and message:

```console runnable
$ cat errors.py
import docker
from docker.errors import APIError, ContainerError, ImageNotFound, NotFound

client = docker.from_env()
try:
    client.containers.get("ghost")
except NotFound as e:
    print(type(e).__name__, e.status_code, e.explanation)
try:
    client.containers.run("alpine:3.22", ["sh", "-c", "echo oops >&2; exit 3"], remove=True)
except ContainerError as e:
    print(type(e).__name__, e.exit_status, e.stderr)
try:
    client.containers.create("lab/none:1")
except ImageNotFound as e:
    print(type(e).__name__, e.status_code, e.explanation)
try:
    client.containers.run("lab/none:1")
except ImageNotFound as e:
    print("never printed")
except NotFound as e:
    print(type(e).__name__, e.status_code, e.explanation)
c = client.containers.run("alpine:3.22", ["sleep", "60"], detach=True, name="sdk-busy")
try:
    c.remove()
except APIError as e:
    print(type(e).__name__, e.status_code, e.explanation)
    print(isinstance(e, NotFound), e.is_client_error())
c.remove(force=True)
print([k.__name__ for k in ImageNotFound.__mro__[:4]])
$ python3 errors.py
NotFound 404 No such container: ghost
ContainerError 3 b'oops\n'
ImageNotFound 404 No such image: lab/none:1
NotFound 404 failed to resolve reference "docker.io/lab/none:1": docker.io/lab/none:1: not found
APIError 409 cannot remove container "ace8dde2963dbd81bd1a764a3faa5fa47dc6b4c6d275433a3d6b67e1ff102af7": container is running: stop the container before removing or force remove
False True
['ImageNotFound', 'NotFound', 'APIError', 'HTTPError']
```

- `NotFound` is the API's 404: `get("ghost")` asked for a container that does not exist.
- A foreground `run()` of a container that exits with a code other than 0 raises `ContainerError`, with the exit status and the container's stderr. (`remove=True` still removed the container.)
- `containers.create()` of a missing image raises `ImageNotFound`, a subclass of `NotFound`.
- `containers.run()` of the same image does **not** raise `ImageNotFound`, although its documentation says it does (from the docstring) "`docker.errors.ImageNotFound` If the specified image does not exist." `run()` catches the `ImageNotFound` of the create, pulls the image, and the pull fails with a plain `NotFound` (the registry has no such image). An `except ImageNotFound` misses it; catch `NotFound`.
- Removing a running container is a 409 conflict: `APIError`, the parent of all of them. `is_client_error()` is true for any 4xx status.
- The last line is the class hierarchy: `ImageNotFound` → `NotFound` → `APIError` → `requests`' `HTTPError`.

```quiz
id: sdk-run-missing
question: "`client.containers.run(\"lab/tool:9\")` names an image that exists neither locally nor in the registry. Which `except` clause catches the error?"
options:
  - text: "`except docker.errors.NotFound`, because `run` pulls the image and the pull fails with `NotFound`"
    correct: true
  - text: "`except docker.errors.ImageNotFound`, as the documentation of `run` says"
    why: "The create's ImageNotFound is caught inside run, which then pulls; the pull raises plain NotFound."
  - text: "`except docker.errors.ContainerError`"
    why: "ContainerError is for a container that ran and exited with a non-zero code."
explain: "`containers.create` raises `ImageNotFound`; `containers.run` pulls first and raises the pull's `NotFound`. Catching `NotFound` covers both, since `ImageNotFound` is its subclass."
```

### The low-level client

`client.api` is an `APIClient`: a method per endpoint, taking and returning plain dictionaries.

```console runnable
$ cat lowlevel.py
import docker

api = docker.from_env().api
created = api.create_container("alpine:3.22", ["echo", "low", "level"], name="sdk-low")
print(created)
api.start(created["Id"])
print(api.wait(created["Id"]))
print(api.logs(created["Id"]))
for c in api.containers(all=True, filters={"name": "sdk-low"}):
    print(type(c).__name__, c["Names"], c["State"], c["Status"][:6])
print(api.inspect_container("sdk-low")["Config"]["Cmd"])
api.remove_container("sdk-low")
$ python3 lowlevel.py
{'Id': '1e828f16cf46e74cc2570aabffe27d37c805b615d7c2344c873d3e462e4e9cd7', 'Warnings': []}
{'StatusCode': 0}
b'low level\n'
dict ['/sdk-low'] exited Exited
['echo', 'low', 'level']
```

- `create_container` returns the API's own answer, `Id` and `Warnings`.
- `containers()` is `GET /containers/json`: a list of dictionaries (`dict`), with `Names` starting with `/` as the API stores them.
- The high-level models are built on these calls; use the low-level client for anything the models do not cover.

### Streams

```console runnable
$ cat stream.py
import time
import docker

client = docker.from_env()
since = int(time.time())
c = client.containers.run("alpine:3.22", ["sh", "-c", "for i in 1 2 3; do echo tick $i; sleep 1; done"], detach=True, name="sdk-ticker")
for line in c.logs(stream=True, follow=True):
    print("log:", line)
result = c.exec_run("true") if c.status == "running" else None
c.remove()
until = int(time.time()) + 1
for e in client.events(since=since, until=until, decode=True, filters={"container": "sdk-ticker"}):
    print(e["Type"], e["Action"], e["Actor"]["Attributes"]["name"])
$ python3 stream.py
log: b'tick 1\n'
log: b'tick 2\n'
log: b'tick 3\n'
container create sdk-ticker
container start sdk-ticker
container die sdk-ticker
container destroy sdk-ticker
```

- `logs(stream=True, follow=True)` is a generator: each line arrived as the container wrote it, one second apart, and the loop ended when the container stopped.
- The `result` line does nothing: `c.status` is still the cached `created`, so `exec_run` is never called.
- `events()` with `since` and `until` returns the events in that window and stops. Without `until` it waits for new events forever, like `docker events`. `decode=True` turns each event into a dictionary; `filters` works as in `docker events --filter`.

```console runnable
$ cat execs.py
import docker

client = docker.from_env()
c = client.containers.run("alpine:3.22", ["sleep", "60"], detach=True, name="sdk-exec")
r = c.exec_run(["sh", "-c", "hostname; exit 4"])
print(r)
print(r.exit_code, r.output)
print(c.exec_run("cat /etc/alpine-release", demux=True))
c.remove(force=True)
$ python3 execs.py
ExecResult(exit_code=4, output=b'606ce4fcf6cf\n')
4 b'606ce4fcf6cf\n'
ExecResult(exit_code=0, output=(b'3.22.6\n', None))
```

- `exec_run` is `docker exec`: it returns an `ExecResult` with `exit_code` and `output`. It does not raise for a non-zero exit code: 4 is just returned.
- `demux=True` returns stdout and stderr separately, as a pair: `(b'3.22.6\n', None)`, with `None` because nothing was written to stderr.

### API versions

```console runnable
$ cat versions.py
import docker

print(docker.DockerClient(version="1.44").api.api_version)
print(docker.DockerClient(version="1.44").containers.run("alpine:3.22", ["echo", "old", "api"], remove=True))
try:
    docker.DockerClient(version="1.30").containers.list()
except docker.errors.APIError as e:
    print(e.status_code, e.explanation)
$ python3 versions.py
1.44
b'old api\n'
400 client version 1.30 is too old. Minimum supported API version is 1.40, please upgrade your client to a newer version
```

- `version="1.44"` pins the API version: every request goes to `/v1.44/…`, and the daemon answers the way that version did. A tool pinned this way keeps working when the daemon is upgraded, as long as the daemon still accepts 1.44.
- `1.30` is older than the daemon's `MinAPIVersion` of `1.40`: the daemon refuses every request with a 400.

### Other engines, and contexts

```console runnable
$ cat remote.py
import docker

node2 = docker.DockerClient(base_url="ssh://node2", use_ssh_client=True)
print(node2.info()["Name"], len(node2.containers.list(all=True)))
try:
    docker.DockerClient(base_url="ssh://node2").info()
except Exception as e:
    print(type(e).__name__, e)
$ python3 remote.py
node2 0
SSHException Server 'node2' not found in known_hosts
```

- `DockerClient(base_url=…)` connects anywhere the CLI can: `ssh://`, `tcp://` (with a `docker.tls.TLSConfig`) or `unix://`.
- `use_ssh_client=True` runs your `ssh` command, with its keys, config and `known_hosts`. node2 answered: it has no containers.
- Without it the SDK uses paramiko, an SSH library of its own, and paramiko looks up `known_hosts` by exact host name. Your nodes trust each other through one wildcard line:

```console runnable
$ cut -d" " -f1,2 /home/learner/.ssh/known_hosts
node* ssh-ed25519
```

  `ssh` matches `node2` against `node*`; paramiko does not, and fails with `Server 'node2' not found in known_hosts`. Use `use_ssh_client=True` whenever your `ssh` setup works.

The SDK does not follow `docker context use`, but it can read the contexts:

```console runnable
$ docker context create sdk-n2 --docker host=ssh://node2 >/dev/null && docker context use sdk-n2
Successfully created context "sdk-n2"
sdk-n2
Current context is now "sdk-n2"
$ docker info --format "{{.Name}}"
node2
$ cat contexts.py
import docker

print(docker.from_env().info()["Name"])
ctx = docker.ContextAPI.get_current_context()
print(ctx.Name, ctx.Host)
print(docker.DockerClient(base_url=ctx.Host, use_ssh_client=True).info()["Name"])
$ python3 contexts.py
node1
sdk-n2 ssh://node2
node2
$ docker context use default && docker context rm sdk-n2
default
Current context is now "default"
sdk-n2
```

- `docker context create` printed its message to stderr, past `>/dev/null`; `context use` printed the name to stdout and its message to stderr. The CLI's current context is `sdk-n2`, and `docker info` answered from node2.
- `from_env()` still reached node1: contexts belong to the CLI's configuration, and `from_env` reads only the environment.
- `docker.ContextAPI.get_current_context()` reads the current context from the CLI's configuration, and its `Host` can be passed as `base_url`.

```quiz
id: sdk-env
question: "A script calls `docker.from_env()`. The user ran `docker context use node2` earlier, and no DOCKER_ variables are set. Which engine does the script reach?"
options:
  - text: "The local socket, because `from_env` does not read the CLI's contexts"
    correct: true
  - text: "node2, because the current context is in config.json"
    why: "Contexts belong to the CLI. from_env reads DOCKER_HOST and friends, and falls back to the local socket."
  - text: "Neither: from_env fails without DOCKER_HOST"
    why: "Without DOCKER_HOST it uses the default socket."
explain: "Pass `base_url`, set `DOCKER_HOST`, or read the context with `docker.ContextAPI.get_current_context()`."
```

```quiz
id: sdk-cached-status
question: "`c = client.containers.run(\"alpine\", \"true\", detach=True)`, then `c.wait()`. What is `c.status` now?"
options:
  - text: "The status from when `c` was made, `created`, until `c.reload()`"
    correct: true
  - text: "`exited`, because `wait()` updates the object"
    why: "wait returns the exit code; it does not refresh the model's attributes."
  - text: "`running`"
    why: "The value is a copy taken when the object was made, and the container has exited since."
explain: "Model attributes are a snapshot of `docker inspect`. Call `reload()` before reading `status` or `attrs`."
```

## The Go SDK

The CLI, Compose and buildx are Go programs built on this client, and so are most tools that manage containers. Docker's own example lists containers:

```go
package main

import (
	"context"
	"fmt"
	"log"

	"github.com/moby/moby/client"
)

func main() {
	ctx := context.Background()
	apiClient, err := client.New(client.FromEnv, client.WithUserAgent("my-application/1.0.0"))
	if err != nil {
		log.Fatal(err)
	}
	defer apiClient.Close()

	containers, err := apiClient.ContainerList(ctx, client.ContainerListOptions{})
	if err != nil {
		log.Fatal(err)
	}

	for _, container := range containers.Items {
		fmt.Println(container.ID)
	}
}
```

- `client.New` takes options. `client.FromEnv` reads the same `DOCKER_HOST`, `DOCKER_API_VERSION`, `DOCKER_CERT_PATH` and `DOCKER_TLS_VERIFY` variables as the CLI.
- The shape repeats across the client: a `context.Context` for cancellation, a method per endpoint such as `ContainerCreate`, `ContainerStart` or `ImagePull`, an options struct, and a result plus an error. `ContainerList` returns a result whose `Items` are the containers.
- Logs come back as the framed stream from the previous lesson, and `stdcopy.StdCopy` from `github.com/moby/moby/api/pkg/stdcopy` splits it into stdout and stderr, which the Python SDK did for you.
- Older code imports `github.com/docker/docker/client` and calls `client.NewClientWithOpts(client.FromEnv, client.WithAPIVersionNegotiation())`: the same client under its previous module path.

```quiz
id: go-logs
question: "A Go tool copies `ContainerLogs` output straight to os.Stdout, and the terminal shows stray characters at the start of lines. Why?"
options:
  - text: "The container has no TTY, so the output is framed, and the 8-byte headers are printed as text"
    correct: true
  - text: "The API returns logs gzipped"
    why: "The logs are not compressed; the stray bytes are frame headers."
  - text: "The tool asked for a newer API version than the daemon supports"
    why: "That fails the request with an error instead of returning output."
explain: "stdcopy.StdCopy reads the frames and writes each payload to the right stream."
```

## The Compose SDK

(from the docs) "The `docker/compose` package can be used as a Go library by third-party applications to programmatically manage containerized applications defined in Compose files." The `docker compose` plugin is itself a thin command line over that package: each command builds a service with `compose.NewComposeService` and calls one of its methods (from the source of `cmd/compose`).

The page's example loads a project and starts it:

```go
package main

import (
    "context"
    "log"

	"github.com/docker/cli/cli/command"
	"github.com/docker/cli/cli/flags"
    "github.com/docker/compose/v5/pkg/api"
    "github.com/docker/compose/v5/pkg/compose"
)

func main() {
    ctx := context.Background()

	dockerCLI, err := command.NewDockerCli()
	if err != nil {
		log.Fatalf("Failed to create docker CLI: %v", err)
	}
	err = dockerCLI.Initialize(&flags.ClientOptions{})
	if err != nil {
		log.Fatalf("Failed to initialize docker CLI: %v", err)
	}
	
    // Create a new Compose service instance
    service, err := compose.NewComposeService(dockerCLI)
    if err != nil {
        log.Fatalf("Failed to create compose service: %v", err)
    }

    // Load the Compose project from a compose file
    project, err := service.LoadProject(ctx, api.ProjectLoadOptions{
        ConfigPaths: []string{"compose.yaml"},
        ProjectName: "my-app",
    })
    if err != nil {
        log.Fatalf("Failed to load project: %v", err)
    }

    // Start the services defined in the Compose file
    err = service.Up(ctx, project, api.UpOptions{
        Create: api.CreateOptions{},
        Start:  api.StartOptions{},
    })
    if err != nil {
        log.Fatalf("Failed to start services: %v", err)
    }

    log.Printf("Successfully started project: %s", project.Name)
}
```

- The SDK sits on top of the **docker CLI's** own objects: `command.NewDockerCli()` and `Initialize` read your `config.json`, contexts and `DOCKER_*` variables, as `docker` does. So a Compose SDK program follows `docker context use`, unlike the Python SDK.
- `LoadProject` does what `docker compose config` does: reads the files, `.env` and interpolation, and returns the project model.
- `Up` takes the project and the options of `docker compose up`, split into `Create` and `Start`.

### What `NewComposeService` sets up

`NewComposeService` takes options after the CLI. The page's example:

```go
    // Create a custom output buffer to capture logs
    var outputBuffer bytes.Buffer

    // Create a compose service with custom options
    service, err := compose.NewComposeService(dockerCLI,
        compose.WithOutputStream(&outputBuffer),          // Redirect output to custom writer
        compose.WithErrorStream(os.Stderr),               // Use stderr for errors
        compose.WithMaxConcurrency(4),                    // Limit concurrent operations
        compose.WithPrompt(compose.AlwaysOkPrompt()),     // Auto-confirm all prompts
    )
```

Without options, (from the source, Compose 5.5.1) the service starts with no concurrency limit (`maxConcurrency: -1`) and no dry run. Two defaults matter for a program:

- Without `WithPrompt`, a question such as "recreate this volume?" is printed with `fmt.Println`, a warning "Compose is running without a 'prompt' component to interact with user" is logged, and the **default answer** is used. `WithPrompt(compose.AlwaysOkPrompt())` answers yes to everything.
- Without `WithEventProcessor`, progress events go to an internal `ignore` processor: nothing is shown. The page calls `NewQuietWriter` the default; the effect is the same, since `display.Quiet()` also drops every event.

The options, from the source:

| Option | What it sets | The CLI's equivalent |
| --- | --- | --- |
| `WithOutputStream(w)`, `WithErrorStream(w)`, `WithInputStream(r)`, `WithStreams(out, err, in)` | where output such as `logs` and `ps` goes, and where prompts read | the terminal |
| `WithMaxConcurrency(n)` | the limit of parallel Engine calls | `--parallel`, `COMPOSE_PARALLEL_LIMIT` |
| `WithPrompt(p)` | how questions are answered | `-y`, `--yes` |
| `WithDryRun` | an Engine client that changes nothing | `--dry-run` |
| `WithContextInfo(info)` | what the service knows about the context | the current context |
| `WithProxyConfig(map)` | the proxy build arguments | `proxies` in `config.json` |
| `WithEventProcessor(p)` | who receives the progress events | `--progress` |

`WithDryRun` is an option itself, passed without parentheses: `compose.NewComposeService(dockerCLI, compose.WithDryRun)`.

### Events

A progress processor implements `api.EventProcessor` (from the source):

```go
type EventProcessor interface {
	// Start is triggered as a Compose operation is starting with context
	Start(ctx context.Context, operation string)
	// On notify about (sub)task and progress processing operation
	On(events ...Resource)
	// Done is triggered as a Compose operation completed
	Done(operation string, success bool)
}
```

Each event is an `api.Resource` with `ID`, `ParentID`, `Text`, `Details`, `Status` (`Working`, `Done`, `Warning` or `Error`), and `Current`, `Total` and `Percent` for downloads.

The page gets the names wrong for Compose 5.5.1. It says `WithEventProcessor(progress.EventProcessor)` and lists "three ready-to-use `EventProcessor` implementations" (it then lists four) as `progress.NewTTYWriter(io.Writer)`, `progress.NewPlainWriter(io.Writer)`, `progress.NewJSONWriter()` and `progress.NewQuietWriter()`. In 5.5.1 the interface is `api.EventProcessor`, and the four writers are in the package `github.com/docker/compose/v5/cmd/display`:

| The page says | Compose 5.5.1 | `--progress` |
| --- | --- | --- |
| `progress.NewTTYWriter(io.Writer)` | `display.Full(out, info io.Writer, detached bool)` | `tty` |
| `progress.NewPlainWriter(io.Writer)` | `display.Plain(out io.Writer)` | `plain` |
| `progress.NewJSONWriter()` | `display.JSON(out io.Writer)` | `json` |
| `progress.NewQuietWriter()` | `display.Quiet()` | `quiet` |

The CLI's `--progress` flag picks one of these four (from the source, `selectEventProcessor`), always writing to the CLI's **stderr**: `tty` gets `Full`, `plain` gets `Plain`, `quiet` and `none` get `Quiet`, `json` gets `JSON` (and switches the log format to JSON), and the default `auto` picks `Full` when stderr is a terminal and `Plain` otherwise. So the CLI's output **is** what each processor writes. `display.JSON` writes one JSON object per event:

```console runnable
$ docker compose --progress json up -d
{"id":"Image busybox:1.37","status":"Working","text":"Pulling"}
{"id":"af820adcc158","parent_id":"Image busybox:1.37","status":"Working","text":"Pulling fs layer","details":"0B"}
{"id":"af820adcc158","parent_id":"Image busybox:1.37","status":"Working","text":"Downloading","details":"1.049MB","current":1048576,"total":1900773,"percent":55}
{"id":"af820adcc158","parent_id":"Image busybox:1.37","status":"Done","text":"Download complete","details":"0B","percent":100}
{"id":"af820adcc158","parent_id":"Image busybox:1.37","status":"Working","text":"Extracting","details":"1B","current":1}
…
{"id":"af820adcc158","parent_id":"Image busybox:1.37","status":"Working","text":"Extracting","details":"2B","current":2}
{"id":"af820adcc158","parent_id":"Image busybox:1.37","status":"Working","text":"Extracting","details":"2B","current":2}
{"id":"9eac587a9921","parent_id":"Image busybox:1.37","status":"Done","text":"Download complete","details":"0B","percent":100}
{"id":"af820adcc158","parent_id":"Image busybox:1.37","status":"Done","text":"Pull complete","details":"0B","percent":100}
{"id":"Image busybox:1.37","status":"Done","text":"Pulled"}
{"id":"Network sdkdemo_default","status":"Working","text":"Creating"}
{"id":"Network sdkdemo_default","status":"Working","text":"Creating"}
{"id":"Network sdkdemo_default","status":"Done","text":"Created"}
{"id":"Network sdkdemo_default","status":"Done","text":"Created"}
{"id":"Container sdkdemo-web-1","status":"Working","text":"Creating"}
{"id":"Container sdkdemo-web-1","status":"Done","text":"Created"}
{"id":"Container sdkdemo-web-1","status":"Working","text":"Starting"}
{"id":"Container sdkdemo-web-1","status":"Done","text":"Started"}
```

- `id` is the resource, `status` is the `Status` as text, `text` the step.
- The pull's layer events carry `parent_id`, the image they belong to, and download progress: `current` and `total` in bytes, and `percent`.
- `Extracting` came ten times with the same `current` (nine are left out above): the processor receives every progress update the Engine sends, repeated or not.
- Every object ends with a newline, so a program can read the stream line by line.

`WithDryRun` swaps the Engine client for one that pretends (from the source, `dryrun.NewDryRunClient`). The writers have a `dryRun` field for a `DRY-RUN MODE` prefix and a `"dry-run"` key, but nothing sets it in 5.5.1 (`// FIXME(ndeloof) (re)implement support for dry-run`), so a dry run prints the same events as a real one:

```console runnable
$ docker compose --dry-run up -d
 Network sdkdemo_default Creating 
 Network sdkdemo_default Creating 
 Network sdkdemo_default Created 
 Network sdkdemo_default Created 
 Container sdkdemo-web-1 Creating 
 Container sdkdemo-web-1 Created 
 Container sdkdemo-web-1 Starting 
 Container sdkdemo-web-1 Started 
$ docker compose --progress json --dry-run up -d
{"id":"Network sdkdemo_default","status":"Working","text":"Creating"}
{"id":"Network sdkdemo_default","status":"Working","text":"Creating"}
{"id":"Network sdkdemo_default","status":"Done","text":"Created"}
{"id":"Network sdkdemo_default","status":"Done","text":"Created"}
{"id":"Container sdkdemo-web-1","status":"Working","text":"Creating"}
{"id":"Container sdkdemo-web-1","status":"Done","text":"Created"}
{"id":"Container sdkdemo-web-1","status":"Working","text":"Starting"}
{"id":"Container sdkdemo-web-1","status":"Done","text":"Started"}
$ docker compose ps -a --format "{{.Name}}" | wc -l
0
```

- Both commands printed `Created` and `Started`, and neither created anything: `docker compose ps -a` afterwards counted `0` containers.

Errors are not events: `Up` returns them to your program. With `--progress json`, the CLI itself turns the returned error and its log warnings into JSON (from the source, `makeJSONError` and logrus's JSON formatter):

```console runnable
$ cat compose.yaml
version: "3.9"
name: sdkdemo
services:
  web:
    image: busybox:1.37
    command: ["/nonexistent"]
    stop_grace_period: 1s
$ docker compose --progress json up -d; echo "exit $?"
{"level":"warning","msg":"/home/learner/lab/sdk/compose/compose.yaml: the attribute `version` is obsolete, it will be ignored, please remove it to avoid potential confusion","time":"2026-09-30T06:46:40Z"}
{"id":"Network sdkdemo_default","status":"Working","text":"Creating"}
{"id":"Network sdkdemo_default","status":"Working","text":"Creating"}
{"id":"Network sdkdemo_default","status":"Done","text":"Created"}
{"id":"Network sdkdemo_default","status":"Done","text":"Created"}
{"id":"Container sdkdemo-web-1","status":"Working","text":"Creating"}
{"id":"Container sdkdemo-web-1","status":"Done","text":"Created"}
{"id":"Container sdkdemo-web-1","status":"Working","text":"Starting"}
{"error":true,"message":"Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: \"/nonexistent\": stat /nonexistent: no such file or directory"}
exit 1
$ docker compose --progress plain up -d; echo "exit $?"
time="2026-09-30T06:46:41Z" level=warning msg="/home/learner/lab/sdk/compose/compose.yaml: the attribute `version` is obsolete, it will be ignored, please remove it to avoid potential confusion"
 Container sdkdemo-web-1 Starting 
Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "/nonexistent": stat /nonexistent: no such file or directory
exit 1
```

- The warning about `version` is a log line; in JSON mode it has `level`, `msg` and `time`.
- The network's `Creating` and `Created` events came twice, here and in every run above: a processor should not assume one event per step.
- The failed start produced no `Error` event: the last event is `Starting`, and the error came back from `Up` and was printed by the CLI as `{"error":true,"message":…}`.
- The second `up`, in plain mode, found the container already created and only tried to start it again. In plain mode the warning is a logrus text line (`time=… level=warning msg=…`) and the error is the plain message.

### Requirements

The page says to pin `github.com/docker/cli v28.5.2+incompatible`, because "Docker Compose v5 currently depends on `github.com/docker/docker`". That was written for an earlier v5. Compose 5.5.1's own `go.mod` requires `github.com/docker/cli v29.7.2+incompatible` with `github.com/moby/moby/client v0.5.1`, and no longer requires `github.com/docker/docker`; it asks for Go 1.26.3. Match the `docker/cli` version to the `go.mod` of the Compose release you import.

```quiz
id: compose-sdk-events
question: "A Go program uses the Compose SDK and wants each progress event as a JSON line on stdout. With Compose 5.5.1, what does it pass to `NewComposeService`?"
options:
  - text: "`compose.WithEventProcessor(display.JSON(os.Stdout))`, with `display` from `github.com/docker/compose/v5/cmd/display`"
    correct: true
  - text: "`compose.WithEventProcessor(progress.NewJSONWriter())`"
    why: "That is the name on the SDK page; there is no progress.NewJSONWriter in 5.5.1."
  - text: "Nothing: events are printed by default"
    why: "The default processor ignores every event."
explain: "The four writers are display.Full, display.Plain, display.JSON and display.Quiet. The CLI's `--progress json` uses display.JSON on stderr."
```

```mistakes Common mistakes
- **Parsing `docker` output in scripts.** Columns and wording change; the SDK's objects and the API's JSON do not.
- **Reading a model's `status` or `attrs` without `reload()`.** They are a snapshot from when the object was made.
- **Catching `ImageNotFound` around `containers.run`.** `run` pulls a missing image and raises the pull's `NotFound`.
- **Expecting `from_env()` to follow `docker context use`.** Give the SDK an address, or read the context with `ContextAPI`.
- **Printing Go logs without stdcopy.** Framed output shows headers as garbage.
- **Copying the Compose SDK page's writer names.** In Compose 5.5.1 they are `display.Full`, `Plain`, `JSON` and `Quiet`, and the interface is `api.EventProcessor`.
- **Leaving out `WithPrompt` in a non-interactive Compose program.** Every question gets its default answer, with a warning.
```

## Practice

```exercise
id: nightly-cleanup
title: Clean up after the nightly jobs
prompt: |
  Nightly jobs leave containers labelled `job=nightly`. Write a Python script that looks at every **exited** container with that label, in order of name: it removes the ones that exited with 0 and prints `removed <name>`, and keeps the others for inspection, printing `kept <name> <exit code>`. Running containers and containers without the label stay.
file: /home/learner/lab/api/cleanup.py
lang: python
starter: |
  import docker

  client = docker.from_env()
  # your code here
lint:
  - name: Uses the Docker SDK
    match: 'import docker'
before: |
  docker ps -aq -f label=job=nightly | xargs -r docker rm -f >/dev/null
  docker rm -f adhoc >/dev/null 2>&1
  for spec in "backup 0" "report 3" "sync 0"; do set -- $spec; docker run --name nightly-$1 --label job=nightly alpine sh -c "exit $2" >/dev/null 2>&1; done
  docker run -d --name nightly-live --label job=nightly alpine sleep 1d >/dev/null
  docker run --name adhoc alpine true
checks:
  - name: The script reports each exited nightly container, in order of name
    run: python3 /home/learner/lab/api/cleanup.py
    expect: |-
      removed nightly-backup
      kept nightly-report 3
      removed nightly-sync
  - name: The failed and the running nightly containers, and adhoc, are left
    run: docker ps -a --format '{{.Names}}' -f name=nightly -f name=adhoc | sort
    expect: |-
      adhoc
      nightly-live
      nightly-report
solution: |
  import docker

  client = docker.from_env()
  done = client.containers.list(all=True, filters={"label": "job=nightly", "status": "exited"})
  for c in sorted(done, key=lambda c: c.name):
      code = c.attrs["State"]["ExitCode"]
      if code == 0:
          c.remove()
          print("removed", c.name)
      else:
          print("kept", c.name, code)
```

```exercise
id: two-engines
title: One report from two engines
prompt: |
  Write a Python script that prints, for node1 and then node2, the node's name and how many **running** containers there carry the label `lab=report`, one line each, such as `node1 4`. It runs on node1 and reaches node2 over SSH.
file: /home/learner/lab/api/report.py
lang: python
starter: |
  import docker

  engines = {
      "node1": docker.from_env(),
  }
lint:
  - name: Uses the Docker SDK
    match: 'import docker'
before: |
  docker ps -aq -f label=lab=report | xargs -r docker rm -f >/dev/null
  ssh node2 'docker ps -aq -f label=lab=report | xargs -r docker rm -f' >/dev/null
  docker run -d --label lab=report alpine sleep 1d >/dev/null
  docker run -d --label lab=report alpine sleep 1d >/dev/null
  docker run --label lab=report alpine true
  ssh node2 docker run -d --label lab=report alpine sleep 1d >/dev/null
checks:
  - name: The script counts the running report containers on each node
    run: python3 /home/learner/lab/api/report.py
    expect: |-
      node1 2
      node2 1
solution: |
  import docker

  engines = {
      "node1": docker.from_env(),
      "node2": docker.DockerClient(base_url="ssh://node2", use_ssh_client=True),
  }
  for name, client in engines.items():
      running = client.containers.list(filters={"label": "lab=report"})
      print(name, len(running))
```

```exercise
id: safe-get
title: Report missing containers and images
prompt: |
  Write a Python script that reads names from its arguments and prints one line for each, using the SDK:

  - `running <name>` for a running container, and `stopped <name> <exit code>` for one that is not running;
  - `missing <name>` when there is no such container.

  Then, for the image `lab/absent:1`, which exists nowhere, try `client.containers.run` and print `no image` when it fails because the image is missing. The script must not crash.
file: /home/learner/lab/api/safeget.py
lang: python
starter: |
  import sys
  import docker

  client = docker.from_env()
  for name in sys.argv[1:]:
      c = client.containers.get(name)
      print("running", c.name)
  try:
      client.containers.run("lab/absent:1")
  except docker.errors.ImageNotFound:
      print("no image")
lint:
  - name: Uses the Docker SDK
    match: 'import docker'
before: |
  docker rm -f sg-up sg-done >/dev/null 2>&1
  docker run -d --name sg-up alpine sleep 1d >/dev/null
  docker run --name sg-done alpine sh -c 'exit 5'; true
checks:
  - name: Each name, then the missing image
    run: python3 /home/learner/lab/api/safeget.py sg-up sg-done sg-ghost 2>&1
    expect: |-
      running sg-up
      stopped sg-done 5
      missing sg-ghost
      no image
solution: |
  import sys
  import docker

  client = docker.from_env()
  for name in sys.argv[1:]:
      try:
          c = client.containers.get(name)
      except docker.errors.NotFound:
          print("missing", name)
          continue
      if c.status == "running":
          print("running", c.name)
      else:
          print("stopped", c.name, c.attrs["State"]["ExitCode"])
  try:
      client.containers.run("lab/absent:1")
  except docker.errors.NotFound:
      print("no image")
```
