---
id: sdks
title: Scripting Docker with the SDKs
summary: "curl shows how the API works, but a real tool wants objects, errors and streams handled for it. Docker's SDKs for Python and Go wrap the same API. Learn to connect a script to local and remote engines, list, run and remove containers, handle errors, and recognize the Go SDK's shape when you read or write a tool in Go."
minutes: 14
objectives:
  - Connect the Python SDK to the local engine and to another host's engine
  - Run, list, filter and remove containers from Python, and handle a missing object
  - Read a Go program that uses the Engine SDK
sources:
  - title: Develop with Docker Engine SDKs
    url: https://docs.docker.com/reference/api/engine/sdk/
  - title: Engine SDK examples
    url: https://docs.docker.com/reference/api/engine/sdk/examples/
resources:
  - title: Docker SDK for Python
    url: https://docker-py.readthedocs.io/en/stable/
    kind: reference
    note: "The high-level client, its models and the low-level APIClient."
  - title: "Go: github.com/moby/moby/client"
    url: https://pkg.go.dev/github.com/moby/moby/client
    kind: reference
    note: "The Go client's functions and options."
---

## Why an SDK

A shell script that parses `docker` output breaks when a column moves, and curl leaves stream frames, pagination of events and error codes to you. The SDKs speak the API and hand you objects:

| Language | Package | Kept by |
| --- | --- | --- |
| Go | `github.com/moby/moby/client` | Docker; the CLI, Compose and buildx use it |
| Python | `docker` on PyPI | Docker |
| C#, Java, Node.js, Ruby, Rust and more | community libraries | their authors, listed in the docs |

Your nodes have the Python SDK installed; elsewhere, `pip install docker`.

## The Python SDK

`docker.from_env()` connects the way the CLI does without a context: `DOCKER_HOST`, `DOCKER_TLS_VERIFY` and `DOCKER_CERT_PATH` if set, the local socket otherwise, and it agrees on an API version with the daemon.

```python
import docker

client = docker.from_env()
print(client.version()["ApiVersion"])   # 1.56

# docker run --rm alpine echo hello world: returns the output
print(client.containers.run("alpine", ["echo", "hello", "world"], remove=True))

# detached: returns a Container object
c = client.containers.run("alpine", "sh -c 'echo out; echo err >&2; exit 3'", detach=True)
print(c.wait())                          # {'StatusCode': 3}
print(c.logs(stdout=False, stderr=True)) # b'err\n', frames already decoded
c.remove()
```

Lists take the same filters as the API, as a dictionary, and each object's full `docker inspect` is in `.attrs`:

```python
for c in client.containers.list(all=True, filters={"label": "job=nightly", "status": "exited"}):
    print(c.name, c.status, c.attrs["State"]["ExitCode"])
```

Errors are exceptions. `docker.errors.NotFound` is the API's 404, `docker.errors.APIError` any other error response:

```console
>>> client.containers.get("ghost")
docker.errors.NotFound: 404 Client Error for http+docker://localhost/v1.56/containers/ghost/json: Not Found ("No such container: ghost")
```

`client.containers`, `images`, `volumes`, `networks` and the rest are the high-level API. `client.api` is the low-level one, a method per endpoint, for anything the models do not cover.

### Other engines

`docker.DockerClient(base_url=…)` connects anywhere the CLI can:

```python
node2 = docker.DockerClient(base_url="ssh://root@node2", use_ssh_client=True)

tls = docker.tls.TLSConfig(
    ca_cert="/root/lab/tls/ca.pem",
    client_cert=("/root/lab/tls/cert.pem", "/root/lab/tls/key.pem"),
    verify=True,
)
node2_tls = docker.DockerClient(base_url="tcp://node2:2376", tls=tls)
```

`use_ssh_client=True` runs your `ssh` command, with its keys, config and `known_hosts`. Without it the SDK uses paramiko, an SSH library of its own, which does not understand every `known_hosts` entry: the `node*` pattern your nodes use makes it fail with `Server 'node2' not found in known_hosts`. Either way the SSH extra must be installed, `pip install "docker[ssh]"`. The SDK does not read the CLI's contexts: give it the address.

```quiz
id: sdk-env
question: "A script calls `docker.from_env()`. The user ran `docker context use node2` earlier, and no DOCKER_ variables are set. Which engine does the script reach?"
options:
  - text: "The local socket, because the SDK does not read the CLI's contexts"
    correct: true
  - text: "node2, because the current context is in config.json"
    why: "Contexts belong to the CLI. from_env reads DOCKER_HOST and friends, and falls back to the local socket."
  - text: "Neither: from_env fails without DOCKER_HOST"
    why: "Without DOCKER_HOST it uses the default socket."
explain: "Pass base_url, or set DOCKER_HOST, to aim a script at another engine."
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

The shape repeats across the client: a `context.Context` for cancellation, a method per endpoint such as `ContainerCreate`, `ContainerStart` or `ImagePull`, an options struct, and an error. `client.FromEnv` reads the same `DOCKER_HOST`, `DOCKER_API_VERSION`, `DOCKER_CERT_PATH` and `DOCKER_TLS_VERIFY` variables. Logs come back as the framed stream from the previous lesson, and `stdcopy.StdCopy` from `github.com/moby/moby/api/pkg/stdcopy` splits it into stdout and stderr. Older code imports `github.com/docker/docker/client` and calls `client.NewClientWithOpts(client.FromEnv, client.WithAPIVersionNegotiation())`: the same client under its previous module path.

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

## Practice

```exercise
id: nightly-cleanup
title: Clean up after the nightly jobs
prompt: |
  Nightly jobs leave containers labelled `job=nightly`. Write a Python script that looks at every **exited** container with that label, in order of name: it removes the ones that exited with 0 and prints `removed <name>`, and keeps the others for inspection, printing `kept <name> <exit code>`. Running containers and containers without the label stay.
file: /root/lab/api/cleanup.py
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
    run: python3 /root/lab/api/cleanup.py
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
file: /root/lab/api/report.py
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
    run: python3 /root/lab/api/report.py
    expect: |-
      node1 2
      node2 1
solution: |
  import docker

  engines = {
      "node1": docker.from_env(),
      "node2": docker.DockerClient(base_url="ssh://root@node2", use_ssh_client=True),
  }
  for name, client in engines.items():
      running = client.containers.list(filters={"label": "lab=report"})
      print(name, len(running))
```

```mistakes Common mistakes
- **Parsing `docker` output in scripts.** Columns and wording change; the SDK's objects and the API's JSON do not.
- **Expecting an SDK to follow `docker context use`.** Contexts belong to the CLI; give the SDK an address.
- **Printing Go logs without stdcopy.** Framed output shows headers as garbage.
- **Catching every exception the same way.** A `NotFound` is often expected; an `APIError` usually is not.
```
