---
id: docker-inside-ci
title: Docker inside CI
summary: "Many CI systems run each job in a container, and a container has no Docker daemon. Learn the three ways such a job builds images: Docker-in-Docker as a service with TLS, the host's socket mounted into the job, and rootless BuildKit that builds and pushes with no daemon and no privileges; what each costs in security, cache and speed; and why a path in a bind mount means the host's path, not the job's."
minutes: 26
objectives:
  - Run Docker-in-Docker as a CI service with TLS, and connect a client container to it
  - Know what mounting the host's Docker socket into a job gives away, and why its containers are siblings
  - Build and push with rootless BuildKit, daemonless or as a remote builder
  - Choose between the three for a CI system, and know what replaced Kaniko
sources:
  - title: "Docker image: docker (dind)"
    url: https://hub.docker.com/_/docker
  - title: "Rootless mode for BuildKit"
    url: https://github.com/moby/buildkit/blob/master/docs/rootless.md
  - title: Remote driver
    url: https://docs.docker.com/build/builders/drivers/remote/
resources:
  - title: "GitLab: use Docker to build Docker images"
    url: https://docs.gitlab.com/ci/docker/using_docker_build/
    kind: guide
    note: "Docker-in-Docker with TLS, the socket binding, and their trade-offs, for GitLab runners."
  - title: "GitHub Actions: running jobs in a container"
    url: https://docs.github.com/en/actions/how-tos/write-workflows/choose-where-workflows-run/run-jobs-in-a-container
    kind: guide
    note: "container: and services: in a workflow, and what the job's container can reach."
  - title: "Docker Build Cloud"
    url: https://docs.docker.com/build-cloud/
    kind: tool
    note: "Builders that run elsewhere, for CI systems where no job may build locally."
---

## A job with no daemon

GitHub's hosted runners are virtual machines with Docker installed, so a step can run `docker build`. Many CI systems instead start each job in a container: GitLab's Docker and Kubernetes executors, Jenkins agents on Kubernetes, GitHub's `container:` jobs and runners on Kubernetes. The job gets the image it asked for, and no Docker daemon. There are three ways to give it one, or to do without:

| | Docker-in-Docker | Mounted socket | Rootless BuildKit |
| --- | --- | --- | --- |
| Daemon | a new one per job, in a privileged container | the host's | none, or a shared BuildKit |
| Privileges | `--privileged` | none for the job, but the socket is root on the host | none |
| Cache | empty each job | the host's, shared by every job | a cache backend, or a shared BuildKit's |
| Can run containers | yes | yes, beside the job | no, only build |

```diagram docker-in-ci
```

## Docker-in-Docker

The `docker:dind` image runs a Docker daemon. As a service next to the job, it gives the job a daemon of its own that disappears with it. It needs `--privileged`: the daemon mounts filesystems and makes namespaces and cgroups, which an unprivileged container may not.

With `DOCKER_TLS_CERTDIR=/certs`, the default, the daemon makes a certificate authority, a server certificate and a client certificate at start, and listens on port `2376` with TLS. A client that shares the `/certs/client` folder reaches it:

```sh runnable
docker network create ci
docker volume create ci-certs
docker run -d --privileged --name dind --network ci --network-alias docker \
  -e DOCKER_TLS_CERTDIR=/certs -v ci-certs:/certs/client docker:29-dind

docker run --rm --network ci \
  -e DOCKER_HOST=tcp://docker:2376 -e DOCKER_TLS_VERIFY=1 -e DOCKER_CERT_PATH=/certs/client \
  -v ci-certs:/certs/client:ro docker:29-cli docker version --format '{{.Server.Version}}'
```

Run, that is a daemon of version 29.8.2 answering over TLS, and a certificate authority the
daemon generated for itself at start:

```console runnable
$ docker run --rm --network ci -e DOCKER_HOST=tcp://docker:2376 -e DOCKER_TLS_VERIFY=1 \
    -e DOCKER_CERT_PATH=/certs/client -v ci-certs:/certs/client:ro docker:29-cli \
    docker version --format '{{.Server.Version}}'
29.8.2
$ docker exec dind find /certs -type f | sort
/certs/ca/cert.pem
/certs/ca/cert.srl
/certs/ca/key.pem
/certs/client/ca.pem
/certs/client/cert.pem
/certs/client/csr.pem
/certs/client/key.pem
/certs/client/openssl.cnf
/certs/server/ca.pem
/certs/server/cert.pem
/certs/server/csr.pem
/certs/server/key.pem
/certs/server/openssl.cnf
$ docker exec dind netstat -ltn | grep -E ':(2375|2376) '
tcp        0      0 :::2376                 :::*                    LISTEN
```

Three directories: the authority that signs both ends, the server certificate the daemon listens
with, and the client certificate the job presents. Only `/certs/client` is shared with the job, and
the daemon listens on **2376 only** - there is no plaintext port to find.

GitLab CI says the same in its own terms: a `services:` entry for the daemon, and the three variables in the job.

```yaml title=".gitlab-ci.yml"
build:
  image: docker:29-cli
  services:
    - docker:29-dind
  variables:
    DOCKER_HOST: tcp://docker:2376
    DOCKER_TLS_CERTDIR: "/certs"
    DOCKER_TLS_VERIFY: "1"
    DOCKER_CERT_PATH: "/certs/client"
  script:
    - docker build -t "$CI_REGISTRY_IMAGE:$CI_COMMIT_SHORT_SHA" .
    - docker push "$CI_REGISTRY_IMAGE:$CI_COMMIT_SHORT_SHA"
```

Setting `DOCKER_TLS_CERTDIR` to an empty string turns TLS off and moves the daemon to port `2375`, where anything on the network that reaches it controls a privileged daemon. Keep TLS.

With the default in place, both wrong ways in are refused. A client that reaches 2376 without the
certificates is talking HTTP to an HTTPS listener, and 2375 is not open at all:

```console runnable
$ docker run --rm --network ci -e DOCKER_HOST=tcp://docker:2376 docker:29-cli docker version
Error response from daemon: Client sent an HTTP request to an HTTPS server.
$ docker run --rm --network ci -e DOCKER_HOST=tcp://docker:2375 docker:29-cli docker version
Cannot connect to the Docker daemon at tcp://docker:2375. Is the docker daemon running?
```

The costs: every job starts with an empty `/var/lib/docker`, so every base image is pulled again and nothing is cached unless a cache backend brings it; and a privileged container is as strong as the host's kernel, which is why shared runners rarely allow it.

That emptiness is literal. The daemon in the container has its own `/var/lib/docker`, and it starts
with nothing in it, while the node it runs on has a full image store:

```console runnable
$ docker exec dind docker images -q | wc -l
0
$ docker exec dind docker buildx du | tail -1
Total:		0B
$ docker images -q | wc -l
9
```

```quiz
id: dind-certdir
question: "`docker:dind` starts with the default `DOCKER_TLS_CERTDIR=/certs` and creates three certificate directories. Which does the job get, and what is listening?"
options:
  - text: "Only `/certs/client`, and the daemon listens on 2376 with TLS and nothing on 2375 - so there is no plaintext port to find"
    correct: true
  - text: "All of `/certs`, since the job needs the CA key to verify the server"
    why: "Verifying needs the CA *certificate*, which is in `/certs/client/ca.pem`. The CA key stays in the container."
  - text: "Only `/certs/server`, which holds the credentials a client presents"
    why: "`/certs/server` is what the daemon listens with. The job presents `/certs/client`."
  - text: "`/certs/client`, with 2375 also open for clients that cannot do TLS"
    why: "`netstat -ltn` shows 2376 only. A client sent at 2375 gets `Is the docker daemon running?`"
explain: "The daemon generates its own CA at start and signs both ends with it: `/certs/ca` signs, `/certs/server` is the listener's, `/certs/client` is the job's. Setting `DOCKER_TLS_CERTDIR` to an empty string turns TLS off and moves the daemon to 2375, where anything that reaches it controls a privileged daemon - which is why a client arriving at 2376 without certificates gets `Client sent an HTTP request to an HTTPS server.` rather than a way in."
```

```quiz
id: dind-empty-store
question: "Inside the dind container, `docker images -q | wc -l` is 0 and `docker buildx du` totals 0B, while the node running it has nine images. Why, and what does it cost?"
options:
  - text: "The daemon in the container has its own `/var/lib/docker`, which starts empty - so every job pulls its base images again and caches nothing unless a cache backend brings it in"
    correct: true
  - text: "The images are there but hidden, because the container's daemon lists only images it built itself"
    why: "There is nothing to hide: it is a separate store that begins empty."
  - text: "`docker images` inside a privileged container queries the host daemon, which filters by namespace"
    why: "It queries the daemon in the container, reachable on its own socket. No filtering is involved."
  - text: "Only the build cache starts empty; pulled images are shared with the node through the privileged mount"
    why: "Both are empty, and nothing is shared - that is the point of a daemon that disappears with the job."
explain: "That isolation is the feature and the bill: a daemon of its own that vanishes with the job, at the price of a cold store every time. The other cost is the `--privileged` it needs - the daemon mounts filesystems and makes namespaces and cgroups - and a privileged container is as strong as the host's kernel, which is why shared runners rarely allow it."
```

## The host's socket

Mounting `/var/run/docker.sock` into the job hands it the host's daemon:

```console runnable
$ docker run --rm -v /var/run/docker.sock:/var/run/docker.sock docker:29-cli docker ps --format '{{.Names}}'
dind
```

It is fast, and every job shares the host's images and build cache. It is also the host: a job can list and stop other jobs' containers, read their environment, and start a privileged container that mounts the host's root filesystem. Giving a job the socket is giving it root on the machine, so it is only for runners where every job is trusted.

`docker run --use-api-socket` (and Compose's `use_api_socket`) mounts the same socket and also copies every registry login of the client into the container; [[contexts-api-and-plugins]] shows where they end up.

Containers the job starts are **siblings** of the job, not children. The daemon resolves every path on the host, so in `docker run -v "$PWD:/src" …` the `$PWD` of the job's container means that path on the host, which usually does not exist or holds something else. Copy files in with `docker cp`, build with the context sent over the socket, or mount the same host folder into the job at the same path.

Worth doing once, because the failure is silent. The job below has the socket and a directory
mounted at `/jobdir`; the node has a different directory, with a different file in it:

```console runnable
$ docker exec cli ls /jobdir
job-file
$ docker exec cli docker run --rm -v /jobdir:/src busybox:1.37 ls -A /src
$ docker exec cli docker run --rm -v /home/learner/lab/capci/hostdir:/src busybox:1.37 ls -A /src
host-file
```

The first `ls` printed nothing: the daemon looked for `/jobdir` on the node, not in the job. No
error, no warning - and worse, **the daemon created it**, so an empty `/jobdir` now exists on the
node and every later mount of that path will keep succeeding and keep being empty. Naming a real
node path works, which is the whole point: the path belongs to the daemon's machine.

The sibling relationship is just as visible from inside the job:

```console runnable
$ docker exec cli docker ps --format '{{.Names}}'
cli
dind
```

`cli` is the job's own container, listing itself beside everything else on the node.

```quiz
id: sibling-path
question: "A job container has the host's socket mounted and its code at `/builds/app`. It runs `docker run --rm -v /builds/app:/src alpine ls /src`, which lists nothing. Why?"
options:
  - "The job's container has no permission to share folders"
  - text: "The daemon runs on the host and mounts the host's `/builds/app`, not the folder inside the job's container"
    correct: true
  - "alpine cannot read bind mounts"
  - "The socket is read-only"
explain: "The containers are siblings started by the host's daemon, and a bind mount's source is always a path on the daemon's machine."
```

## Rootless BuildKit

A job that only builds and pushes needs no Docker daemon at all. `moby/buildkit:rootless` runs BuildKit as an ordinary user, uid 1000, and `buildctl-daemonless.sh` starts it for one build and stops it afterwards:

```sh runnable
docker run --rm --network host \
  --security-opt seccomp=unconfined --security-opt apparmor=unconfined \
  -e BUILDKITD_FLAGS=--oci-worker-no-process-sandbox \
  -v "$PWD:/work" --entrypoint buildctl-daemonless.sh moby/buildkit:rootless \
  build --frontend dockerfile.v0 --local context=/work --local dockerfile=/work \
  --output type=image,name=localhost:5000/lab/rootless:1,push=true
```

- `seccomp=unconfined` and `apparmor=unconfined` let the unprivileged BuildKit make the user namespace it builds in. No `--privileged`.
- `--oci-worker-no-process-sandbox` runs each `RUN` without a PID namespace of its own, for hosts that forbid mounting a new `/proc`. A `RUN` can then see BuildKit's processes, so only build trusted Dockerfiles with it.
- `buildctl` is BuildKit's own client. `--local` names the context and the folder with the Dockerfile, and `--output` is the same exporter syntax as `docker buildx build --output`.

That build, run against a registry on the node, builds and pushes without a daemon anywhere in
sight:

```console
#4 [1/1] COPY message.txt /
#4 DONE 0.0s

#5 exporting to image
#5 exporting layers 0.1s done
#5 exporting manifest sha256:838c2c2d8216502c2151088f7653efd2c97430c38fb2cbaba8f2825829fd9094 0.0s done
#5 exporting config sha256:9759f024c23e1deb393099be4fa8e174e9546ae2e1e6e8e54ab68a08cb44a5fd done
#5 pushing layers 0.1s done
#5 pushing manifest for localhost:5000/lab/rootless:1@sha256:838c2c2d8216502c2151088f7653efd2c97430c38fb2cbaba8f2825829fd9094 0.0s done
#5 DONE 0.2s
```

`exporting` and `pushing` are one step, `#5`: the exporter writes the image straight to the registry
rather than into a local store and then pushing it. There is no local store to write to. Afterwards
the registry has the tag and the node has no container left:

```console runnable
$ curl -s localhost:5000/v2/lab/rootless/tags/list
{"name":"lab/rootless","tags":["1"]}
$ docker ps -aq --filter ancestor=moby/buildkit:rootless | wc -l
0
```

In Kubernetes, the same image runs as a Deployment that every job shares, and jobs reach it as a **remote** Buildx builder, which also keeps its cache between jobs:

```sh runnable
docker buildx create --name shared --driver remote tcp://buildkitd:1234
docker buildx build --builder shared -t registry.example.com/app:1 --push .
```

Expose that port only with TLS: `docker buildx create` takes `--driver-opt cacert=…,cert=…,key=…`.

Kaniko, the other daemonless builder, was archived by Google in June 2025. Rootless BuildKit replaces it. Docker Build Cloud goes further and runs the builder on Docker's machines, so the job needs neither privileges nor a local cache.

```quiz
id: pick-runner
question: "A shared Kubernetes runner forbids privileged pods and must not give jobs the node's Docker socket. Jobs only build and push images. What fits?"
options:
  - "Docker-in-Docker with TLS"
  - "Mounting the socket read-only"
  - text: "Rootless BuildKit, daemonless in the job or as a shared remote builder"
    correct: true
  - "`docker build` with `DOCKER_HOST` unset"
explain: "Docker-in-Docker needs privileges, and a read-only mount of the socket still lets a client send any API request. Rootless BuildKit builds and pushes with neither."
```

```mistakes
- **Turning off TLS for Docker-in-Docker.** Port 2375 gives anyone on the network a privileged daemon.
- **Mounting the socket on a shared runner.** Every job gets root on the host and can see the others.
- **Bind-mounting the job's paths through a mounted socket.** The daemon reads the host's paths.
- **Expecting DinD to cache between jobs.** Its storage is new each time; use a cache backend.
- **Starting new pipelines on Kaniko.** It is archived; use rootless BuildKit.
```

## Practice

```task
id: dind-tls
title: A daemon of the job's own
goal: "Create the network `ci` and the volume `ci-certs`, and run `docker:29-dind` as `dind` with the alias `docker`, TLS certificates in `/certs` and the client ones in `ci-certs`. Then, from a `docker:29-cli` container that only has `ci-certs` read-only, build `~/lab/ci/inner` as `lab/inner:1` inside that daemon."
hints:
  - "The CLI container needs `DOCKER_HOST=tcp://docker:2376`, `DOCKER_TLS_VERIFY=1` and `DOCKER_CERT_PATH=/certs/client`."
  - "Mount `~/lab/ci/inner` into the CLI container and build from there; the context goes to the daemon over TLS."
  - "The daemon takes a few seconds to make its certificates and start."
setup: |
  mkdir -p /home/learner/lab/ci/inner && cd /home/learner/lab/ci/inner
  echo "built inside the job's own daemon" > message.txt
  printf 'FROM scratch\nCOPY message.txt /\n' > Dockerfile
  docker pull -q docker:29-dind >/dev/null && docker pull -q docker:29-cli >/dev/null
checks:
  - name: dind runs privileged on the ci network, as docker
    run: docker inspect dind --format '{{.State.Running}} {{.HostConfig.Privileged}} {{index .NetworkSettings.Networks.ci.Aliases 0}}' 2>/dev/null
    match: 'true true (docker|dind)'
  - name: It listens with TLS, and its client certificates are in ci-certs
    run: docker exec dind sh -c 'ls /certs/client/cert.pem >/dev/null && netstat -ltn | grep -c ":2376 "' 2>/dev/null; docker inspect dind --format '{{range .Mounts}}{{.Name}} {{end}}' | grep -o ci-certs
    expect: |-
      1
      ci-certs
  - name: lab/inner:1 is in the job's daemon, not the node's
    run: echo "$(docker exec dind docker images -q lab/inner:1 | wc -l) $(docker images -q lab/inner:1 | wc -l)"
    expect: 1 0
solution: |
  docker network create ci
  docker volume create ci-certs
  docker run -d --privileged --name dind --network ci --network-alias docker -e DOCKER_TLS_CERTDIR=/certs -v ci-certs:/certs/client docker:29-dind
  for i in $(seq 1 30); do docker run --rm --network ci -e DOCKER_HOST=tcp://docker:2376 -e DOCKER_TLS_VERIFY=1 -e DOCKER_CERT_PATH=/certs/client -v ci-certs:/certs/client:ro docker:29-cli docker version >/dev/null 2>&1 && break; sleep 1; done
  docker run --rm --network ci -e DOCKER_HOST=tcp://docker:2376 -e DOCKER_TLS_VERIFY=1 -e DOCKER_CERT_PATH=/certs/client -v ci-certs:/certs/client:ro -v /home/learner/lab/ci/inner:/src -w /src docker:29-cli docker build -t lab/inner:1 .
```

```task
id: sibling
title: A sibling through the socket
goal: "From a `docker:29-cli` container with the node's Docker socket mounted, start `busybox:1.37` running `sleep 600` in the background, named `sibling`. Then see where it runs."
hints:
  - "`-v /var/run/docker.sock:/var/run/docker.sock` gives the CLI container the node's daemon."
  - "`docker ps` on the node lists `sibling` beside everything else."
setup: docker pull -q docker:29-cli >/dev/null && docker pull -q busybox:1.37 >/dev/null
checks:
  - name: sibling runs on the node's daemon
    run: docker inspect sibling --format '{{.State.Running}} {{.Config.Image}}'
    expect: true busybox:1.37
  - name: The CLI container that started it is gone
    run: docker ps -a --filter ancestor=docker:29-cli --format '{{.ID}}' | wc -l
    expect: "0"
solution: docker run --rm -v /var/run/docker.sock:/var/run/docker.sock docker:29-cli docker run -d --name sibling busybox:1.37 sleep 600
```

```task
id: rootless-build
title: Build and push with no daemon
goal: "The button below starts a registry on `localhost:5000`. Build `~/lab/ci/inner` with `moby/buildkit:rootless` and `buildctl-daemonless.sh`, without `--privileged`, and push it as `localhost:5000/lab/rootless:1`."
hints:
  - "`--security-opt seccomp=unconfined --security-opt apparmor=unconfined` and `BUILDKITD_FLAGS=--oci-worker-no-process-sandbox` replace `--privileged`."
  - "`--network host` lets BuildKit reach the node's `localhost:5000`."
  - "The output is `type=image,name=localhost:5000/lab/rootless:1,push=true`."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  mkdir -p /home/learner/lab/ci/inner && cd /home/learner/lab/ci/inner
  echo "built inside the job's own daemon" > message.txt
  printf 'FROM scratch\nCOPY message.txt /\n' > Dockerfile
  docker pull -q moby/buildkit:rootless >/dev/null
checks:
  - name: The registry has lab/rootless:1
    run: curl -s localhost:5000/v2/lab/rootless/tags/list | jq -r '.tags // [] | index("1") != null'
    expect: "true"
  - name: No BuildKit container is left behind
    run: docker ps -aq --filter ancestor=moby/buildkit:rootless | wc -l
    expect: "0"
solution: docker run --rm --network host --security-opt seccomp=unconfined --security-opt apparmor=unconfined -e BUILDKITD_FLAGS=--oci-worker-no-process-sandbox -v /home/learner/lab/ci/inner:/work --entrypoint buildctl-daemonless.sh moby/buildkit:rootless build --frontend dockerfile.v0 --local context=/work --local dockerfile=/work --output type=image,name=localhost:5000/lab/rootless:1,push=true
```
