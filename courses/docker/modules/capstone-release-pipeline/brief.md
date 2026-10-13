---
id: brief
title: Brief
summary: "The second capstone ships a small Go service to a three-node swarm the way a team does it every week: one Bake command builds it for two platforms with an SBOM and provenance, a registry on the swarm stores it, cosign signs it, a gate refuses anything unsigned or vulnerable, and the stack runs the digest with updates that drop no request. Read the brief, map each requirement to the module that taught it, plan the registry and the keys, and scaffold the project."
minutes: 24
objectives:
  - Turn each requirement of a release brief into a Docker decision
  - Plan where the registry runs and where its data lives on a swarm
  - Read a Go service written for containers, its version, health check and shutdown
  - Create a signing key pair and an offline signing configuration outside the build context
sources:
  - title: "Deploy a registry server"
    url: https://docs.docker.com/registry/deploying/
  - title: "Deploy a stack to a swarm"
    url: https://docs.docker.com/engine/swarm/stack-deploy/
  - title: "Signing with cosign"
    url: https://docs.sigstore.dev/cosign/signing/signing_with_containers/
resources:
  - title: "SLSA: supply-chain levels for software artifacts"
    url: https://slsa.dev/spec/v1.1/
    kind: spec
    note: "The build levels that provenance and signatures help a release reach."
  - title: "Go: graceful shutdown with http.Server.Shutdown"
    url: https://pkg.go.dev/net/http#Server.Shutdown
    kind: reference
    note: "What Shutdown closes at once, and what it waits for."
  - title: "Go: setting variables at link time"
    url: https://pkg.go.dev/cmd/link
    kind: reference
    note: "The -X flag that writes the version into the binary."
---

## The brief

The first capstone shipped a stack to one host. This one ships a service to a cluster, through the release pipeline that production teams run: build once for every platform, record what went in, sign what you built, refuse what you did not sign, and deploy exactly that digest, so that a bad release costs nobody a request.

Here is the brief:

> The team runs **status**, a small Go web service, on a swarm of three nodes, and ships it several times a week.
>
> 1. One command builds a release for **linux/amd64 and linux/arm64**, from a Bake file, with an **SBOM** and **max provenance** attached.
> 2. Releases go to the team's own registry at **127.0.0.1:5000**, a swarm service that keeps its data in a volume on **node1**.
> 3. Every release is **signed** with the team's key. A **gate** refuses any image that is not pinned by digest, not signed, has no SBOM, or has fixable HIGH or CRITICAL vulnerabilities.
> 4. The stack runs **3 replicas** published on port **8090**, deployed **by digest**, never by tag.
> 5. An update drops **no request**, and a release that fails its health check **rolls itself back**.
> 6. The swarm keeps serving when it loses a node, even a manager, and gets back to full strength when the node returns.

Each line maps to a decision, and each decision to a module you have done:

| Requirement | Docker decision | Module |
| --- | --- | --- |
| 1 | a Bake target with `platforms`, a build stage that cross-compiles from `$BUILDPLATFORM`, `attest` with `type=sbom` and `type=provenance,mode=max` | [[bake]], [[multi-platform-and-cache]], [[supply-chain-security]] |
| 2 | `registry:3` as a service with the constraint `node.hostname==node1` and a named volume; the routing mesh publishes it on every node | [[swarm-fundamentals]], [[registries-and-distribution]] |
| 3 | a cosign key pair and an offline signing configuration; `gate.sh` runs `cosign verify`, reads the SBOM with `imagetools inspect`, and scans with Trivy | [[supply-chain-security]], [[ci-cd]] |
| 4 | a stack file whose image is `127.0.0.1:5000/status@${DIGEST}` | [[swarm-fundamentals]], [[ci-cd]] |
| 5 | a `HEALTHCHECK` in the image, `update_config` with `order: start-first` and `failure_action: rollback`, and a service that finishes its requests on SIGTERM | [[production]], [[swarm-fundamentals]] |
| 6 | three managers, tasks rescheduled from a lost node, and `docker service update --force --update-order stop-first` to spread them again | [[swarm-operations]] |

## The plan

```diagram release-pipeline
```

Two services run on the swarm:

| Service | Image | Where | Published | Storage |
| --- | --- | --- | --- | --- |
| `registry` | `registry:3` | node1 only | `5000` | the volume `registry` at `/var/lib/registry` |
| `status_status` | `127.0.0.1:5000/status@sha256:…` | any node | `8090` → `8080` | none |

`status_status` is the service `status` of the stack `status`: `docker stack deploy` prefixes every service with the stack's name.

### Why the registry is pinned to node1

A service's task can start on any node, and a named volume belongs to the node it was created on. If the registry could move, its next task would start on another node with an empty volume there, and every release would be gone. The constraint `node.hostname==node1` keeps it where its data is. The price is that the registry is down while node1 is, which is why the last lesson fails node3 and not node1. A production registry keeps its data in object storage, S3 or similar, which any node can reach, and runs several replicas behind TLS.

### Why 127.0.0.1:5000 works on every node

`--publish 5000:5000` puts the registry on the **routing mesh**: every node of the swarm listens on port 5000 and forwards to the registry's task, wherever it runs. The service says which mode it is published in:

```console runnable
$ docker service inspect registry --format '{{json .Endpoint.Ports}}' | jq -c '.[]'
{"Protocol":"tcp","TargetPort":5000,"PublishedPort":5000,"PublishMode":"ingress"}
```

`ingress` is the routing mesh. So `127.0.0.1:5000` is the registry from node1, node2 and node3 alike, and each Engine pulls from it when a task of `status` starts there.

Docker also treats registries on `127.0.0.0/8` as local and talks plain HTTP to them, so no certificate is needed. Every Engine carries that exception, and will say so:

```console runnable
$ docker info -f '{{json .RegistryConfig.InsecureRegistryCIDRs}}'
["::1/128","127.0.0.0/8"]
```

That exception is why the name is `127.0.0.1:5000` and not `node1:5000`. Both reach the same registry through the same mesh; only one of them is allowed to do it over HTTP:

```console runnable
$ docker pull -q node1:5000/does-not-exist
Error response from daemon: failed to resolve reference "node1:5000/does-not-exist:latest": failed to do request: Head "https://node1:5000/v2/does-not-exist/manifests/latest": http: server gave HTTP response to HTTPS client
$ docker pull -q 127.0.0.1:5000/does-not-exist
Error response from daemon: failed to resolve reference "127.0.0.1:5000/does-not-exist:latest": 127.0.0.1:5000/does-not-exist:latest: not found
```

Read the two errors against each other. Under the host name the Engine never got as far as asking a question: it dialled `https://`, got an HTTP answer, and stopped. Under `127.0.0.1` it spoke HTTP, asked, and was told the image is not there — `not found` is the registry answering. The same pair from node2 gives the same pair of messages, so this is not something about node1: it is every Engine applying the same rule to the name it was given.

Either name would work with `insecure-registries` in each node's `daemon.json`, which is three files to keep in step for no gain. `127.0.0.1:5000` needs nothing.

```quiz
id: registry-constraint
question: "Why does the registry service have the constraint `node.hostname==node1`?"
options:
  - "Only managers can run registries"
  - text: "Its data is in a named volume on node1, and a task started on another node would get an empty volume there"
    correct: true
  - "The routing mesh only works on node1"
  - "127.0.0.1 only means node1"
explain: "A named volume is local to its node. Storage every node can reach, such as S3, removes the need for the constraint."
```

## The layout

```text
/home/learner/lab/release
├── app/                  the build context: only what the image needs
│   ├── main.go
│   ├── go.mod
│   └── Dockerfile        Lesson 2
├── docker-bake.hcl       Lesson 2
├── meta.json             written by each bake: the digest of what it pushed
├── cosign.key            this lesson: encrypted, outside app/
├── cosign.pub            this lesson: what the gate verifies with
├── offline.json          this lesson: sign without Sigstore's public services
├── gate.sh               Lesson 4
├── stack.yaml            Lesson 5
└── watch.sh              Lesson 6
```

The Bake file names `app/` as the context, so the builder never receives the private key, the stack file or anything else in `~/lab/release`: they are not in the context, so no `COPY` can put them in an image. That is worth proving rather than believing, with the greediest Dockerfile there is:

```dockerfile
FROM alpine:3.22
COPY . /everything
RUN ls -1R /everything
```

```console runnable
$ ls -1 /home/learner/lab/release
app
cosign.key
cosign.pub
offline.json
$ docker build -f /tmp/greedy.Dockerfile --no-cache -t greedy app
#7 [3/3] RUN ls -1R /everything
#7 0.091 /everything:
#7 0.091 go.mod
#7 0.091 main.go
$ docker run --rm greedy ls /everything/cosign.key
ls: /everything/cosign.key: No such file or directory
```

`COPY . /everything` took everything it was offered, and what it was offered was two files. The key is one directory up, which is one directory too far: a context is a boundary the Dockerfile cannot reach past, and `..` in a `COPY` path is an error rather than a way out. This is the reason the keys live beside `app/` and not inside it — not a convention, a mechanism.

(The build above passes `-f` because `app/Dockerfile` is the next lesson's work. Keeping the Dockerfile in the context is the normal arrangement; BuildKit sends it separately either way.)

## The service

`status` is one Go file with no dependencies beyond the standard library:

```go title="app/main.go"
package main

import (
	"context"
	"flag"
	"fmt"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

// set by the build: -ldflags "-X main.version=2 -X main.healthy=false"
var (
	version = "dev"
	healthy = "true"
)

func main() {
	check := flag.Bool("check", false, "ask /health once and exit 0 if it answers 200")
	flag.Parse()
	if *check {
		c := http.Client{Timeout: 2 * time.Second}
		r, err := c.Get("http://127.0.0.1:8080/health")
		if err != nil || r.StatusCode != http.StatusOK {
			os.Exit(1)
		}
		return
	}

	host, _ := os.Hostname()
	mux := http.NewServeMux()
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintf(w, "release %s from %s\n", version, host)
	})
	mux.HandleFunc("/health", func(w http.ResponseWriter, r *http.Request) {
		if healthy != "true" {
			http.Error(w, "unhealthy", http.StatusServiceUnavailable)
			return
		}
		fmt.Fprintln(w, "ok")
	})
	srv := &http.Server{Addr: ":8080", Handler: mux}

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, syscall.SIGTERM, syscall.SIGINT)
	done := make(chan struct{})
	go func() {
		<-stop
		// stop listening, and give the requests in flight up to 5 seconds to finish
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		srv.Shutdown(ctx)
		close(done)
	}()
	fmt.Printf("release %s listening on :8080\n", version)
	if err := srv.ListenAndServe(); err != http.ErrServerClosed {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	<-done
	fmt.Println("stopped")
}
```

Each part is there for the pipeline:

- **`version` and `healthy`** are package variables with defaults. The Go linker's `-X main.version=2` replaces a string variable's value in the binary, so the build writes the release number into it without generating code. `healthy` exists for Lesson 6, which builds a release with `-X main.healthy=false` to see a bad release roll itself back.
- **`/`** answers `release 1 from 3f2a9c1b7d4e`. The host name of a container is its short container ID, so repeated requests show the routing mesh sending them to different tasks, and during an update they show which release answered.
- **`/health`** answers `200 ok`, or `503 unhealthy` when the build said so.
- **`-check`** is the health check. The final image is built `FROM scratch`: it has no shell, no curl and no wget, so the binary checks itself. `status -check` asks its own `/health` on `127.0.0.1:8080` once and exits `0` for a `200` and `1` for anything else, which is exactly what a `HEALTHCHECK` command must do. The same binary serves and checks, so the check cannot drift from the service.
- **SIGTERM** calls `Shutdown`: the server stops accepting connections, closes the idle ones, and waits up to 5 seconds for requests in flight. `main` waits on `done`, because `ListenAndServe` returns as soon as `Shutdown` starts, and returning from `main` would end the requests in flight. A swarm takes a task out of the service's load balancer before it sends the signal, so no new request reaches a task that is stopping; this handler finishes the ones already there. The process runs as PID 1 in its container, which gets no default signal handlers ([[production]]): without `signal.Notify`, SIGTERM would do nothing and the swarm would kill the task after its grace period.

```quiz
id: check-flag
question: "Why does the binary have a `-check` flag instead of the image running `wget` in its HEALTHCHECK?"
options:
  - "wget cannot read HTTP status codes"
  - text: "The image is built FROM scratch, so it has no shell and no wget; the binary is the only program in it"
    correct: true
  - "Swarm ignores health checks that use other programs"
  - "A flag is faster than an HTTP request"
explain: "`HEALTHCHECK CMD [\"/status\", \"-check\"]` in exec form needs no shell. The check still makes a real HTTP request, to the service's own /health."
```

```quiz
id: shutdown-done
question: "Why does `main` wait on `done` after `ListenAndServe` returns?"
options:
  - "To keep the container running forever"
  - text: "ListenAndServe returns as soon as Shutdown starts, and returning from main would end the requests Shutdown is waiting for"
    correct: true
  - "Go requires every channel to be read"
  - "To print a message before exiting"
explain: "Shutdown blocks until the requests in flight finish or the 5-second context ends; main must outlive it."
```

## The keys

The team signs with a key pair of its own, created with cosign as in [[supply-chain-security]]:

```console runnable
$ cd /home/learner/lab/release
$ export COSIGN_PASSWORD=lab-pass
$ cosign generate-key-pair
Private key written to cosign.key
Public key written to cosign.pub
```

- `cosign.key` is the private key, encrypted with `COSIGN_PASSWORD`. Without the variable, cosign asks for the password twice. In a real pipeline the key lives in a secret store or a KMS, and `COSIGN_PASSWORD` comes from a CI secret.
- `cosign.pub` is the public key, which anyone who verifies gets: here, the gate.

cosign 3 records every signature in Rekor, Sigstore's public transparency log, and can ask Fulcio for a short-lived certificate instead of using a key. A key needs neither, and a release in a private registry should not be published to a public log, so the team signs with a configuration that lists no services:

```console runnable
$ cosign signing-config create --no-default-fulcio --no-default-rekor --no-default-tsa --no-default-oidc --out offline.json
$ jq . offline.json
{
  "mediaType": "application/vnd.dev.sigstore.signingconfig.v0.2+json",
  "rekorTlogConfig": {},
  "tsaConfig": {}
}
```

Each `--no-default-…` removes one public service: the certificate authority Fulcio, the transparency log Rekor, a timestamp authority, and the OIDC issuer that proves who is signing. What is left names no service anywhere. The two objects cosign 3.0.6 still writes are empty, and that is the point: `rekorTlogConfig` and `tsaConfig` hold the rules for *how many* logs and timestamp authorities a signature needs, so with no services listed there is nothing to satisfy. `cosign sign --signing-config offline.json` then signs with the key alone, and the gate verifies with `--insecure-ignore-tlog=true`, which says that no log entry is expected.

```command
id: generate-key-pair
question: "Create a cosign key pair named release.key and release.pub, instead of cosign.key and cosign.pub."
accept:
  - cosign generate-key-pair --output-key-prefix release
  - cosign generate-key-pair --output-key-prefix=release
pattern: '^cosign generate-key-pair --output-key-prefix(=| )release$'
explain: "`--output-key-prefix` names both files."
```

## The registry

```console runnable
$ docker volume create registry
registry
$ docker service create --name registry --constraint node.hostname==node1 \
    --mount type=volume,source=registry,target=/var/lib/registry \
    --publish 5000:5000 registry:3
g507hxx1g5tj3nufid6v2tz1n
overall progress: 1 out of 1 tasks
1/1: running   [==================================================>]
verify: Service g507hxx1g5tj3nufid6v2tz1n converged
```

The first line is the service's ID; `registry` is the name you will use instead. Then `docker service create` follows the task until the service **converges**, which is not the same as "started": after the task reports `running`, Docker watches it for five more seconds to be sure it stays that way, counting down through `verify: Waiting 5 seconds to verify that tasks are stable...`. A task that crashes in that window is restarted and the count begins again, so a command that returns `converged` has told you something a bare `started` would not. Add `-d` and it returns as soon as the request is accepted, printing the ID alone:

```console runnable
$ docker service create -d --name probe --constraint node.hostname==node1 alpine:3.22 sleep 600
v6tb3yo6tha64bv5qrseu8axf
$ docker service ls --filter name=probe --format '{{.Name}} {{.Replicas}}'
probe 0/1
```

One line, and `0/1` the moment after: the service exists, the task has not started. That is what a script wants, as long as the script then waits for something — `docker service ps` reaching `Running`, or the health check the service publishes. A script that takes `-d` as "deployed" is a script that reports success before anything is serving.

- **`docker volume create registry`** on node1 creates the volume where the registry will run. `--mount type=volume` would also create it on first use; creating it first makes the plan visible.
- **`--constraint node.hostname==node1`** lets the scheduler place the task only on the node whose host name is `node1`.
- **`--mount type=volume,source=registry,target=/var/lib/registry`** is where `registry:3` stores blobs and manifests.
- **`--publish 5000:5000`** puts port 5000 of every node on the routing mesh.

Every node now reaches it:

```console runnable
$ for n in node1 node2 node3; do echo "$n $(ssh -n $n curl -s -o /dev/null -w '%{http_code}' 127.0.0.1:5000/v2/)"; done
node1 200
node2 200
node3 200
```

`/v2/` is the registry API's base endpoint: `200` means the registry answers and needs no login.

```mistakes
- **A registry with no constraint and a local volume.** The day its task moves, every release is gone.
- **Naming the registry `node1:5000`.** Engines refuse plain HTTP to it unless every node lists it in `insecure-registries`; `127.0.0.1:5000` on the routing mesh needs nothing.
- **The private key inside the build context**, one `COPY . .` away from an image.
- **Signing with the default configuration in a private network**, which tries to publish every signature to a public log.
- **A service that ignores SIGTERM.** It is killed after its grace period, and its requests in flight fail with it.
- **Reading `-d`'s output as "deployed".** It means the request was accepted; `docker service ls` says `0/1` straight after.
```

## Practice

```task
id: scaffold
title: The registry and the keys
goal: |
  The button below makes sure the three nodes form a swarm with node1 as its manager, and writes `app/main.go` and `app/go.mod` from this lesson into `~/lab/release`. Then:

  - run the service **registry** from `registry:3`, only on **node1**, with the volume **registry** at `/var/lib/registry`, publishing port **5000**
  - in `~/lab/release`, create the key pair `cosign.key` and `cosign.pub` with the password `lab-pass`, and the signing configuration `offline.json` with no services
hints:
  - "`docker service create --name registry --constraint node.hostname==node1 --mount type=volume,source=registry,target=/var/lib/registry --publish 5000:5000 registry:3`"
  - "`COSIGN_PASSWORD=lab-pass cosign generate-key-pair` writes both keys without asking."
setup: |
  @include shared/swarm.sh
  docker stack rm status >/dev/null 2>&1
  docker service rm registry >/dev/null 2>&1
  for i in 1 2 3 4 5 6 7 8 9 10; do docker ps -q --filter volume=registry | grep -q . || break; sleep 1; done
  docker volume rm registry >/dev/null 2>&1
  rm -rf /home/learner/lab/release
  @include shared/app.sh
  docker pull -q registry:3 >/dev/null
checks:
  - name: registry runs registry:3, only on node1
    run: docker service inspect registry --format '{{index (split .Spec.TaskTemplate.ContainerSpec.Image "@") 0}} {{range .Spec.TaskTemplate.Placement.Constraints}}{{.}}{{end}}' | tr -d ' '
    expect: registry:3node.hostname==node1
  - name: Its data is in the volume registry
    run: docker service inspect registry --format '{{range .Spec.TaskTemplate.ContainerSpec.Mounts}}{{.Type}} {{.Source}} {{.Target}}{{end}}'
    expect: volume registry /var/lib/registry
  - name: Its task runs on node1
    run: docker service ps registry --filter desired-state=running --format '{{.Node}} {{.CurrentState}}'
    match: '^node1 Running .*'
    within: 30
  - name: Every node reaches it on 127.0.0.1:5000
    run: for n in node1 node2 node3; do printf '%s ' "$(ssh -n $n curl -s -o /dev/null --max-time 3 -w '%{http_code}' 127.0.0.1:5000/v2/)"; done
    expect: 200 200 200
    within: 30
  - name: cosign.key is encrypted, and cosign.pub is its public key
    run: cd /home/learner/lab/release && head -1 cosign.key && head -1 cosign.pub && COSIGN_PASSWORD=lab-pass cosign public-key --key cosign.key 2>/dev/null | cmp -s - cosign.pub && echo matching
    expect: |-
      -----BEGIN ENCRYPTED SIGSTORE PRIVATE KEY-----
      -----BEGIN PUBLIC KEY-----
      matching
  - name: offline.json lists no services
    run: jq -c '[.mediaType, (.caUrls // [] | length), (.rekorTlogUrls // [] | length), (.tsaUrls // [] | length), (.oidcUrls // [] | length)]' /home/learner/lab/release/offline.json
    expect: '["application/vnd.dev.sigstore.signingconfig.v0.2+json",0,0,0,0]'
solution: |
  docker volume create registry
  docker service create --name registry --constraint node.hostname==node1 --mount type=volume,source=registry,target=/var/lib/registry --publish 5000:5000 registry:3
  cd /home/learner/lab/release
  export COSIGN_PASSWORD=lab-pass
  cosign generate-key-pair
  cosign signing-config create --no-default-fulcio --no-default-rekor --no-default-tsa --no-default-oidc --out offline.json
  cd /home/learner
```
