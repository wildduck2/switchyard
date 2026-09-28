---
id: troubleshooting-services
title: Troubleshooting services
summary: A service that shows `0/2` could be waiting for a node, failing to pull, crashing on start, or running fine on the wrong port. Work through a fixed order of commands that tells these apart, read what each task state means, and fix three broken services.
minutes: 15
objectives:
  - Follow a fixed order of commands from `docker service ls` to a task's container
  - Read `Pending`, `Rejected`, `Failed` and `Complete` tasks, and what causes each
  - Find the cause of a crash in `docker service logs`
  - Fix a service in place with `docker service update`
sources:
  - title: "docker service ps"
    url: https://docs.docker.com/reference/cli/docker/service/ps/
  - title: "docker service logs"
    url: https://docs.docker.com/reference/cli/docker/service/logs/
  - title: "Deploy services to a swarm"
    url: https://docs.docker.com/engine/swarm/services/
resources:
  - title: "How services work: tasks and scheduling"
    url: https://docs.docker.com/engine/swarm/how-swarm-mode-works/services/
    kind: docs
    note: "The states a task goes through, from `New` to `Running`."
  - title: "docker service update"
    url: https://docs.docker.com/reference/cli/docker/service/update/
    kind: reference
    note: "Every `-add` and `-rm` option, for fixing a service without recreating it."
---

## A fixed order

When a service misbehaves, go from the whole swarm down to one container, in the same order each time:

1. `docker service ls` shows which service is short of replicas.
2. `docker service ps --no-trunc <service>` shows each task, its node, its state and its error. Without `--no-trunc`, the error is cut off at the most useful part.
3. `docker service logs <service>` shows what the containers printed, from every node, failed tasks included.
4. `docker service inspect --pretty <service>` shows what you actually asked for: image, command, environment, constraints and ports.
5. Only then, on the task's node, `docker ps -a` and `docker inspect` on its container.

`docker node ls` belongs in there too, as a node that is `Down` or drained explains a lot of missing tasks.

## What task states say

Every task ends in one of a few states, and each points somewhere different:

| State | What happened | Where to look |
| --- | --- | --- |
| `Pending` | no node passes the filters | the error: constraints, resources or the per-node limit |
| `Rejected` | a node accepted the task but could not prepare it | the error: usually the image or a mount source |
| `Failed` | the container exited with a non-zero code | `docker service logs` |
| `Complete` | the container exited with 0, or was stopped for failing its health check | the container's health log on its node |
| `Running` | the container runs | if requests still fail: ports and networks |

After a failure, the swarm starts a new task in the same slot, after a 5-second delay by default, so a crashing service leaves a trail. `docker service ps` shows the last five tasks per slot, and `-f desired-state=running` hides the history.

### Pending

```console
$ docker service ps --no-trunc -f desired-state=running --format '{{.CurrentState}} {{.Error}}' reports
Pending 18 seconds ago "no suitable node (scheduling constraints not satisfied on 3 nodes)"
```

The placement lesson covered the three errors: *scheduling constraints not satisfied*, *insufficient resources* and *max replicas per node limit exceed*. Compare `docker service inspect` with `docker node inspect` for the first.

### Rejected

```console
$ docker service create --name typo ngnix:alpine
image ngnix:alpine could not be accessed on a registry to record
its digest. Each node will access ngnix:alpine independently,
possibly leading to different nodes running different
versions of the image.
$ docker service ps --no-trunc --format '{{.Node}} {{.CurrentState}} {{.Error}}' typo
node1 Rejected 2 seconds ago "failed to resolve reference "docker.io/library/ngnix:alpine": docker.io/library/ngnix:alpine: not found"
node3 Rejected 7 seconds ago "failed to resolve reference "docker.io/library/ngnix:alpine": docker.io/library/ngnix:alpine: not found"
```

The warning on create was the first clue. A private image without `--with-registry-auth` fails the same way on the nodes that lack the login. A bind mount whose source directory is missing on the node is rejected too.

### Failed

```console
$ docker service ps --no-trunc --format '{{.Node}} {{.CurrentState}} {{.Error}}' worker
node1 Failed 4 seconds ago "task: non-zero exit (1)"
node1 Failed 10 seconds ago "task: non-zero exit (1)"
$ docker service logs --tail 2 worker
worker.1.c8jqj72r15dz@node1    | error: QUEUE_URL is not set
worker.2.cqycgk59linj@node2    | error: QUEUE_URL is not set
```

The swarm only knows the exit code. The reason is in the logs, and each line says which task and node it came from.

### Complete

A task whose health check keeps failing is stopped and replaced. nginx exits cleanly when stopped, so the task ends `Complete` with no error at all. The container stays on its node, and its health log says what went wrong:

```console
$ docker inspect -f '{{.State.Health.Status}}: {{(index .State.Health.Log 0).Output}}' sick.1.ieicnungz1ngv214y1oboiqvy
unhealthy: wget: can't connect to remote host: Connection refused
```

### Running, but not answering

```console
$ docker service ls --format '{{.Name}} {{.Replicas}} {{.Ports}}' --filter name=shopfront
shopfront 2/2 *:8090->8080/tcp
$ wget -qO- http://node1:8090
wget: can't connect to remote host (172.19.0.3): Connection refused
```

The routing mesh forwards to port 8080 in the container, where nothing listens: nginx listens on 80. *Connection refused* means the request got all the way to the container. A timeout points at networks or firewalls instead.

```quiz
id: failed-next
question: "A task keeps ending in `Failed` with *task: non-zero exit (1)*. What do you run next?"
options:
  - text: "`docker service logs` on the service"
    correct: true
  - "`docker node ls`"
  - "`docker service ps --no-trunc` again"
  - "`docker service update --force`"
explain: The error only has the exit code. What the program printed before exiting is in its logs, which `docker service logs` collects from every node.
```

```command
id: ps-no-trunc
question: Show every task of the service `api` with its full, untruncated error.
accept: [docker service ps --no-trunc api]
pattern: '^docker service ps --no-trunc api$'
placeholder: docker service ps …
```

## Fix in place

Fix a service with `docker service update` rather than removing and recreating it. It keeps the service's history and address, and it is a rolling update, so a mistake in the fix can be rolled back. Most settings have an `-add` and a `-rm` option:

| Fix | Option |
| --- | --- |
| a constraint | `--constraint-rm node.labels.teir==backend --constraint-add node.labels.tier==backend` |
| an environment variable | `--env-add QUEUE_URL=redis://queue:6379` |
| a published port | `--publish-rm 8080 --publish-add 8090:80` |
| the image | `--image nginx:alpine` |

`--publish-rm` takes the **target** port, the one inside the container. `--publish-rm 8090` in the example above fails with *duplicate published ports provided*, because 8090 is still published when the new rule adds it again.

```mistakes
- **Reading truncated errors.** `docker service ps` cuts the error column. Add `--no-trunc`.
- **Looking only on node1.** `docker ps` shows this node's containers. The failing task may be on node3; `docker service ps` says where.
- **Recreating instead of updating.** Removing a service throws away its history, the very trail that explains the failure.
- **Trusting `2/2`.** Running tasks can still serve nothing. Test the service from outside, as a user would.
```

## Practice

```task
id: fix-pending
title: Tasks that never start
goal: |
  The service **reports** has 2 replicas and none of them run. Find out why, and fix the service, not the nodes' labels, so both tasks run on node2, the node labelled `tier=backend`.
hints:
  - "`docker service ps --no-trunc reports`, then compare the service's constraint with `docker node inspect node2`."
  - "`--constraint-rm` removes the old constraint exactly as it was written."
setup: |
  @include shared/cluster.sh
  for n in node1 node2 node3; do docker node update --availability active --label-rm teir $n >/dev/null 2>&1; done
  docker node update --label-add tier=backend node2 >/dev/null
  docker service rm reports >/dev/null 2>&1
  docker service create -d -q --name reports --replicas 2 --constraint node.labels.teir==backend nginx:alpine >/dev/null
checks:
  - name: reports is constrained to tier=backend
    run: docker service inspect -f '{{join .Spec.TaskTemplate.Placement.Constraints ","}}' reports
    match: 'node\.labels\.tier ?== ?backend'
  - name: No node was given a teir label
    run: docker node inspect -f '{{index .Spec.Labels "teir"}}' node1 node2 node3 | tr -d '\n'
    expect: ""
  - name: Both tasks run on node2
    run: docker service ps reports -f desired-state=running --format '{{.Node}} {{.CurrentState}}' | grep Running | cut -d' ' -f1 | tr '\n' ' '
    expect: node2 node2
    within: 30
solution: |
  docker service ps --no-trunc reports
  docker service update --constraint-rm node.labels.teir==backend --constraint-add node.labels.tier==backend reports
```

```task
id: fix-crash
title: A service that keeps crashing
goal: |
  The service **worker** keeps failing. Read its logs to find out why, and fix it. Its queue is at `redis://queue:6379`.
hints:
  - "`docker service logs worker`"
  - "`--env-add NAME=value`"
setup: |
  @include shared/cluster.sh
  docker service rm worker >/dev/null 2>&1
  docker service create -d -q --name worker --replicas 2 busybox sh -c '[ -n "$QUEUE_URL" ] || { echo "error: QUEUE_URL is not set" >&2; exit 1; }; echo "connected to $QUEUE_URL"; exec sleep 86400' >/dev/null
checks:
  - name: worker sets QUEUE_URL
    run: docker service inspect -f '{{range .Spec.TaskTemplate.ContainerSpec.Env}}{{println .}}{{end}}' worker | grep '^QUEUE_URL='
    expect: QUEUE_URL=redis://queue:6379
  - name: worker runs 2 of 2
    run: docker service ls --filter name=worker --format '{{.Replicas}}'
    expect: 2/2
    within: 40
solution: |
  docker service logs worker
  docker service update --env-add QUEUE_URL=redis://queue:6379 worker
```

```task
id: fix-port
title: Running, but not answering
goal: |
  **shopfront** runs 2 of 2, yet `http://node1:8090` refuses connections. Find out why and fix it, keeping port 8090 as the published port.
hints:
  - "`docker service inspect --pretty shopfront` shows the ports. Which port does nginx listen on?"
  - "`--publish-rm` takes the target port."
setup: |
  @include shared/cluster.sh
  docker service rm shopfront >/dev/null 2>&1
  docker service create -d -q --name shopfront --replicas 2 --publish 8090:8080 nginx:alpine >/dev/null
checks:
  - name: Port 8090 goes to port 80 in the container
    run: docker service inspect -f '{{range .Spec.EndpointSpec.Ports}}{{.PublishedPort}}:{{.TargetPort}} {{end}}' shopfront
    expect: "8090:80"
  - name: Every node answers on 8090
    run: for n in node1 node2 node3; do wget -qO- -T 3 http://$n:8090; done | grep -c '<h1>Welcome to nginx'
    expect: "3"
    within: 30
solution: docker service update --publish-rm 8080 --publish-add 8090:80 shopfront
```
