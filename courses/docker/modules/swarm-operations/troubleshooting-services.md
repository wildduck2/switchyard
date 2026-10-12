---
id: troubleshooting-services
title: Troubleshooting services
summary: A service that shows `0/2` could be waiting for a node, failing to pull, crashing on start, failing its health check, or running fine on the wrong port. Work through a fixed order of commands that tells these apart, read every task state and the code behind its error, read the logs with every option, and fix five broken services in place.
minutes: 40
objectives:
  - Follow a fixed order of commands from `docker service ls` to a task's container
  - Read `Pending` errors, and say which scheduler filter produced each
  - Tell `Rejected` from `Failed`, and find the cause of each
  - Read `docker service logs` with its options, and make `--details` show something
  - Explain why an unhealthy task can end `Complete` with no error
  - Control restarts with the restart policy, and fix a service in place with `docker service update`
  - Know what each `service update --*-rm` option matches on, and that a removal which matches nothing still exits 0
sources:
  - title: "Swarm task states"
    url: https://docs.docker.com/engine/swarm/how-swarm-mode-works/swarm-task-states/
  - title: "docker service ps"
    url: https://docs.docker.com/reference/cli/docker/service/ps/
  - title: "docker service logs"
    url: https://docs.docker.com/reference/cli/docker/service/logs/
  - title: "Deploy services to a swarm: pending services"
    url: https://docs.docker.com/engine/swarm/services/#pending-services
resources:
  - title: "How services work"
    url: https://docs.docker.com/engine/swarm/how-swarm-mode-works/services/
    kind: docs
    note: "Tasks, slots and scheduling."
  - title: "docker service update"
    url: https://docs.docker.com/reference/cli/docker/service/update/
    kind: reference
    note: "Every `-add` and `-rm` option, for fixing a service without creating it again."
  - title: "swarmkit: the scheduler's filters"
    url: https://github.com/moby/swarmkit/blob/master/manager/scheduler/filter.go
    kind: tool
    note: "Where each `no suitable node` explanation comes from."
  - title: "swarmkit: the task model"
    url: https://github.com/moby/swarmkit/blob/master/design/task_model.md
    kind: spec
    note: "Tasks, their states and who moves them along."
---

## A fixed order

When a service misbehaves, go from the whole swarm down to one container, in the same order each time:

1. **`docker service ls`**: which service is short of replicas.
2. **`docker service ps --no-trunc <service>`**: each task, its node, its state and its error. Without `--no-trunc` the error is cut off, usually just before the useful part.
3. **`docker service inspect --pretty <service>`**: what was actually asked for: image, command, environment, constraints, ports.
4. **`docker service logs <service>`**: what the containers printed, from every node, failed tasks included.
5. **`docker inspect <task>`**: one task's whole status, on any manager.
6. Only then, on the task's node, **`docker ps -a`** and **`docker inspect`** on its container.

Add **`docker node ls`** whenever tasks are missing: a node that is `Down`, drained or paused explains a lot. Here is that order on six broken services, on the usual swarm: node1 the manager, node2 and node3 workers, and node2 labelled `tier=backend`.

## Pending: no node will take it

```console runnable
$ docker service create -d -q --name reports --replicas 2 --constraint node.labels.teir==backend nginx:alpine >/dev/null; sleep 3; docker service ls; docker service ps reports; docker service ps --no-trunc --format '{{.Name}} {{.CurrentState}} | {{.Error}}' reports
ID             NAME      MODE         REPLICAS   IMAGE          PORTS
ob7ofennwmcm   reports   replicated   0/2        nginx:alpine
ID             NAME        IMAGE          NODE      DESIRED STATE   CURRENT STATE           ERROR                              PORTS
fft5wguk2yih   reports.1   nginx:alpine             Running         Pending 2 seconds ago   "no suitable node (scheduling …"
bn5n4veuf461   reports.2   nginx:alpine             Running         Pending 2 seconds ago   "no suitable node (scheduling …"
reports.1 Pending 3 seconds ago | "no suitable node (scheduling constraints not satisfied on 3 nodes)"
reports.2 Pending 3 seconds ago | "no suitable node (scheduling constraints not satisfied on 3 nodes)"
```

- **`0/2`**: `REPLICAS` is running tasks against wanted tasks.
- **`Pending 2 seconds ago`**: the task exists, and no node has been chosen. **`NODE`** is empty.
- **`"no suitable node (scheduling …"`**: the default table cuts the error.
- **`no suitable node (scheduling constraints not satisfied on 3 nodes)`**: with `--no-trunc` and a `--format` of three fields, all of it.

The service's own description:

```console runnable
$ docker service inspect --pretty reports; docker node inspect -f '{{.Description.Hostname}} {{.Spec.Labels}}' node1 node2 node3

ID:		ob7ofennwmcm577v9sdq5kcuy
Name:		reports
Service Mode:	Replicated
 Replicas:	2
Placement:
 Constraints:	[node.labels.teir==backend]
UpdateConfig:
 Parallelism:	1
 On failure:	pause
 Monitoring Period: 5s
 Max failure ratio: 0
 Update order:      stop-first
RollbackConfig:
 Parallelism:	1
 On failure:	pause
 Monitoring Period: 5s
 Max failure ratio: 0
 Rollback order:    stop-first
ContainerSpec:
 Image:		nginx:alpine@sha256:df221db836e1754089190208cee7eeda94f233197056426eda74a43ab1abeac2
 Init:		false
Resources:
Endpoint Mode:	vip

node1 map[]
node2 map[tier:backend]
node3 map[]
```

- **`Constraints: [node.labels.teir==backend]`**: `teir`, not `tier`.
- **`Image: nginx:alpine@sha256:df22…`**: the digest the CLI pinned at create time (the rolling updates lesson).
- **`UpdateConfig`**, **`RollbackConfig`**: the defaults, since none were given.
- **`node2 map[tier:backend]`**: the label the constraint meant.

Fix the service, not the nodes:

```console runnable
$ docker service update -d -q --constraint-rm node.labels.teir==backend --constraint-add node.labels.tier==backend reports >/dev/null; sleep 6; docker service ps --format '{{.Name}} {{.Node}} {{.DesiredState}} {{.CurrentState}}' reports
reports.1 node2 Running Running 5 seconds ago
reports.1  Shutdown Shutdown 5 seconds ago
reports.2 node2 Running Running 5 seconds ago
reports.2  Shutdown Shutdown 5 seconds ago
```

- **`reports.1 node2 Running Running 5 seconds ago`**: both tasks on node2, the only `tier=backend` node.
- **`reports.1  Shutdown Shutdown 5 seconds ago`**: the old pending task, with no node, shut down by the update. Its error is gone too (`manager/scheduler/scheduler.go`):

```go
		newT := *t
		newT.Status.Timestamp = ptypes.MustTimestampProto(time.Now())
		sv := service.SpecVersion
		tv := newT.SpecVersion
		if sv != nil && tv != nil && sv.Index > tv.Index {
			log.G(ctx).WithField("task.id", t.ID).Debug(
				"task belongs to old revision of service",
			)
			if t.Status.State == api.TaskStatePending && t.DesiredState >= api.TaskStateShutdown {
				log.G(ctx).WithField("task.id", t.ID).Debug(
					"task is desired shutdown, scheduler will go ahead and do so",
				)
				newT.Status.State = api.TaskStateShutdown
				newT.Status.Err = ""
			}
		} else {
			if explanation != "" {
				newT.Status.Err = "no suitable node (" + explanation + ")"
			} else {
				newT.Status.Err = "no suitable node"
			}
```

- **`sv.Index > tv.Index`**: the service has a newer version than the task.
- **`newT.Status.State = api.TaskStateShutdown`** and **`newT.Status.Err = ""`**: a pending task of an old version that should shut down simply does. Otherwise it keeps its `no suitable node` error and is tried again.

How the scheduler picks a node, and words the error (from the source, swarmkit `manager/scheduler/pipeline.go`):

```go
	defaultFilters = []Filter{
		// Always check for readiness first.
		&ReadyFilter{},
		&ResourceFilter{},
		&PluginFilter{},
		&ConstraintFilter{},
		&PlatformFilter{},
		&HostPortFilter{},
		&MaxReplicasFilter{},
	}
```

```go
// Process a node through the filter pipeline.
// Returns true if all filters pass, false otherwise.
func (p *Pipeline) Process(n *NodeInfo) bool {
	for i, entry := range p.checklist {
		if entry.enabled && !entry.f.Check(n) {
			// Immediately stop on first failure.
			p.checklist[i].failureCount++
			return false
		}
	}
	for i := range p.checklist {
		p.checklist[i].failureCount = 0
	}
	return true
}
```

```go
// Explain returns a string explaining why a task could not be scheduled.
func (p *Pipeline) Explain() string {
	var explanation string

	// Sort from most failures to least

	sortedByFailures := make([]checklistEntry, len(p.checklist))
	copy(sortedByFailures, p.checklist)
	sort.Sort(sort.Reverse(checklistByFailures(sortedByFailures)))

	for _, entry := range sortedByFailures {
		if entry.failureCount > 0 {
			if len(explanation) > 0 {
				explanation += "; "
			}
			explanation += entry.f.Explain(entry.failureCount)
		}
	}

	return explanation
}
```

- **`defaultFilters`**: every node goes through these checks in order: ready and active, enough resources, plugins, constraints, platform, a free host-mode port, the per-node limit.
- **`Immediately stop on first failure`**: a node is counted against the first filter it fails, and only that one.
- **`Explain`**: the explanation lists each filter that failed, most failures first, joined by `; `. **`on 3 nodes`** is that count.

The other filters in action:

```console runnable
$ docker service create -d -q --name big --reserve-memory 500G nginx:alpine >/dev/null; docker service create -d -q --name spread --replicas 4 --replicas-max-per-node 1 nginx:alpine >/dev/null; sleep 6; docker service ps --no-trunc --format '{{.Name}} {{.CurrentState}} | {{.Error}}' big spread | sort
big.1 Pending 6 seconds ago | "no suitable node (insufficient resources on 3 nodes)"
spread.1 Running 5 seconds ago |
spread.2 Pending 5 seconds ago | "no suitable node (max replicas per node limit exceed)"
spread.3 Running 5 seconds ago |
spread.4 Running 5 seconds ago |
```

- **`insufficient resources on 3 nodes`**: `--reserve-memory 500G` is more than any node has. From the docs: "If you specify a very large value, such as 500 GB, the task stays pending forever, unless you really have a node which can satisfy it."
- **`max replicas per node limit exceed`**: four tasks, three nodes, `--replicas-max-per-node 1`. Three run, the fourth waits for a fourth node.

And a swarm with nowhere to go:

```console runnable
$ docker service rm big spread reports >/dev/null; for n in node1 node2 node3; do docker node update --availability drain $n >/dev/null; done; docker service create -d -q --name waiting --replicas 3 nginx:alpine >/dev/null; sleep 3; docker service ps --no-trunc --format '{{.Name}} {{.CurrentState}} | {{.Error}}' waiting; docker node update --availability active node2 >/dev/null; sleep 8; docker service ps --format '{{.Name}} {{.Node}} {{.CurrentState}}' waiting; for n in node1 node3; do docker node update --availability active $n >/dev/null; done; sleep 5; docker service ps --format '{{.Name}} {{.Node}}' waiting
waiting.1 Pending 2 seconds ago | "no suitable node (3 nodes not available for new tasks)"
waiting.2 Pending 2 seconds ago | "no suitable node (3 nodes not available for new tasks)"
waiting.3 Pending 2 seconds ago | "no suitable node (3 nodes not available for new tasks)"
waiting.1 node2 Running 7 seconds ago
waiting.2 node2 Running 7 seconds ago
waiting.3 node2 Running 7 seconds ago
waiting.1 node2
waiting.2 node2
waiting.3 node2
```

- **`3 nodes not available for new tasks`**: every node drained. The `ReadyFilter` wants `Ready` **and** `Active`:

```go
// Check returns true if the task can be scheduled into the given node.
func (f *ReadyFilter) Check(n *NodeInfo) bool {
	return n.Status.State == api.NodeStatus_READY &&
		n.Spec.Availability == api.NodeAvailabilityActive
}

// Explain returns an explanation of a failure.
func (f *ReadyFilter) Explain(nodes int) string {
	if nodes == 1 {
		return "1 node not available for new tasks"
	}
	return fmt.Sprintf("%d nodes not available for new tasks", nodes)
}
```

- **`waiting.1 node2`**, **`waiting.2 node2`**, **`waiting.3 node2`**: node2 came back first, and got all three tasks.
- And after node1 and node3 are active again, all three are still on node2. The scheduler places new tasks; it does not move running ones. From the docs: "In reality, the first node to become available gets all of the tasks, so this is not a good thing to do in a production environment."

The docs' own tip: "If your only intention is to prevent a service from being deployed, scale the service to 0 instead of trying to configure it in such a way that it remains in `pending`."

## Rejected: a node took it, and could not prepare it

A typo in an image name, in a registry nobody runs. `localhost:5000` means each node itself, and no node runs a registry:

```console runnable
$ docker service create -d --name ghost localhost:5000/nope:1; sleep 20; docker service ls --filter name=ghost; docker service ps --no-trunc --format '{{.Name}} {{.Node}} {{.DesiredState}} {{.CurrentState}} | {{.Error}}' ghost
image localhost:5000/nope:1 could not be accessed on a registry to record
its digest. Each node will access localhost:5000/nope:1 independently,
possibly leading to different nodes running different
versions of the image.

npqfqxzehs1yy2pkax7k2n6xj
ID             NAME      MODE         REPLICAS   IMAGE                   PORTS
npqfqxzehs1y   ghost     replicated   0/1        localhost:5000/nope:1
ghost.1 node2 Ready Rejected 4 seconds ago | "failed to resolve reference "localhost:5000/nope:1": failed to do request: Head "https://localhost:5000/v2/nope/manifests/1": dial tcp [::1]:5000: connect: connection refused"
ghost.1 node1 Shutdown Rejected 9 seconds ago | "failed to resolve reference "localhost:5000/nope:1": failed to do request: Head "https://localhost:5000/v2/nope/manifests/1": dial tcp [::1]:5000: connect: connection refused"
ghost.1 node3 Shutdown Rejected 14 seconds ago | "failed to resolve reference "localhost:5000/nope:1": failed to do request: Head "https://localhost:5000/v2/nope/manifests/1": dial tcp [::1]:5000: connect: connection refused"
ghost.1 node1 Shutdown Rejected 19 seconds ago | "failed to resolve reference "localhost:5000/nope:1": failed to do request: Head "https://localhost:5000/v2/nope/manifests/1": dial tcp [::1]:5000: connect: connection refused"
ghost.1 node1 Shutdown Rejected 19 seconds ago | "failed to resolve reference "localhost:5000/nope:1": failed to do request: Head "https://localhost:5000/v2/nope/manifests/1": dial tcp [::1]:5000: connect: connection refused"
```

- **`image localhost:5000/nope:1 could not be accessed on a registry to record its digest.`**: the first clue, at create time. The CLI could not pin a digest, and says each node will try on its own.
- **`npqf…`**: the service ID, printed since `-q` was left out.
- **`Rejected`**: the node accepted the task, and failed to prepare it.
- **`failed to resolve reference "localhost:5000/nope:1"`** and **`dial tcp [::1]:5000: connect: connection refused`**: the pull error itself, from the node.
- **`node2`**, **`node1`**, **`node3`**, **`node1`**: each new try may land on another node.
- **`Ready`** in the desired state of the newest task, then **`Shutdown`** for the older ones: the next try, waiting.
- Five lines: the swarm keeps the last five tasks of a slot (`docker swarm update --task-history-limit`).

Why the error is the pull's own, and not a vaguer one (from the source, `daemon/cluster/executor/container/controller.go`, the end of `Prepare`):

```go
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-r.pulled:
			if r.pullErr != nil {
				// NOTE(stevvooe): We always try to pull the image to make sure we have
				// the most up to date version. This will return an error, but we only
				// log it. If the image truly doesn't exist, the create below will
				// error out.
				//
				// This gives us some nice behavior where we use up to date versions of
				// mutable tags, but will still run if the old image is available but a
				// registry is down.
				//
				// If you don't want this behavior, lock down your image to an
				// immutable tag or digest.
				log.G(ctx).WithError(r.pullErr).Error("pulling image failed")

				// If the image is not available locally, the pull error is the
				// actual cause, so return it instead of the misleading
				// "No such image" error that would otherwise result from the
				// container create below. If the image _is_ available, keep
				// going: a task whose image is already on the node must not be
				// failed just because the registry could not be reached, for
				// example when the task carries no registry credentials.
				if !r.adapter.imageExists(ctx) {
					return r.pullErr
				}
			}
		}
	}
	if err := r.adapter.create(ctx); err != nil {
		if cerrdefs.IsConflict(err) {
			if _, err := r.adapter.inspect(ctx); err != nil {
				return err
			}

			// container is already created. success!
			return exec.ErrTaskPrepared
		}

		return err
	}
```

- **`We always try to pull the image`**: every task pulls, even when the node has the image, to pick up a changed tag.
- **`log it`**: a failed pull alone is not fatal, if the image is already on the node. A registry that is down does not stop tasks whose image is cached.
- **`if !r.adapter.imageExists(ctx)`**: the image is not here either, so the pull error is the task's error, "instead of the misleading "No such image" error".
- **`r.adapter.create(ctx)`**: then the container is created. Errors up to here are `Rejected`.

The swarm tries again after a delay. From swarmkit `manager/orchestrator/restart/restart.go`, in `Restart`:

```go
	n := store.GetNode(tx, t.NodeID)

	restartTask.DesiredState = api.TaskStateReady

	var restartDelay time.Duration
	// Restart delay is not applied to drained nodes
	if n == nil || n.Spec.Availability != api.NodeAvailabilityDrain {
		if t.Spec.Restart != nil && t.Spec.Restart.Delay != nil {
			var err error
			restartDelay, err = gogotypes.DurationFromProto(t.Spec.Restart.Delay)
			if err != nil {
				log.G(ctx).WithError(err).Error("invalid restart delay; using default")
				restartDelay, _ = gogotypes.DurationFromProto(defaults.Service.Task.Restart.Delay)
			}
		} else {
			restartDelay, _ = gogotypes.DurationFromProto(defaults.Service.Task.Restart.Delay)
		}
	}

	waitStop := true

	// Normally we wait for the old task to stop running, but we skip this
	// if the old task is already dead or the node it's assigned to is down.
	if (n != nil && n.Status.State == api.NodeStatus_DOWN) || t.Status.State > api.TaskStateRunning {
		waitStop = false
	}
```

- **`restartTask.DesiredState = api.TaskStateReady`**: the `Ready` above. The new task waits there until the delay passes, then gets `Running`.
- **`defaults.Service.Task.Restart.Delay`**: 5 seconds, unless `--restart-delay` says otherwise: the five-second steps above.
- **`Restart delay is not applied to drained nodes`**: a task leaving a drained node is replaced at once.

One task, in full, from any manager:

```console runnable
$ t=$(docker service ps -q ghost | head -1); docker inspect -f '{{.Status.State}} | {{.Status.Message}} | {{.Status.Err}}' $t; docker inspect -f '{{json .Status}}' $t; docker inspect -f '{{.DesiredState}} {{.Slot}} {{.NodeID}}' $t
rejected | preparing | failed to resolve reference "localhost:5000/nope:1": failed to do request: Head "https://localhost:5000/v2/nope/manifests/1": dial tcp [::1]:5000: connect: connection refused
{"Timestamp":"2026-10-05T21:57:36.704093004Z","State":"rejected","Message":"preparing","Err":"failed to resolve reference \"localhost:5000/nope:1\": failed to do request: Head \"https://localhost:5000/v2/nope/manifests/1\": dial tcp [::1]:5000: connect: connection refused","ContainerStatus":{"ContainerID":"","PID":0,"ExitCode":0},"PortStatus":{}}
ready 1 sdpt8pxnsz1gxyg128d2en9lf
```

- **`rejected | preparing | failed to resolve …`**: `.Status.State`, `.Status.Message`, the step it was in, and `.Status.Err`.
- **`"ContainerID":""`**: no container was ever made.
- **`ready 1 sdpt…`**: this task's desired state, its slot and its node's ID. `docker inspect` finds tasks by ID like containers and images.

The same `Rejected`, with a bind mount whose source is not on the node:

```console runnable
$ docker service create -d -q --name files --mount type=bind,source=/srv/nope,target=/data nginx:alpine >/dev/null; sleep 8; docker service ps --no-trunc --format '{{.Name}} {{.Node}} {{.CurrentState}} | {{.Error}}' files | head -3
files.1 node1 Rejected 2 seconds ago | "invalid mount config for type "bind": bind source path does not exist: /srv/nope"
files.1 node1 Rejected 7 seconds ago | "invalid mount config for type "bind": bind source path does not exist: /srv/nope"
files.1 node3 Rejected 7 seconds ago | "invalid mount config for type "bind": bind source path does not exist: /srv/nope"
```

- **`invalid mount config for type "bind": bind source path does not exist: /srv/nope`**: a bind mount in a service needs its source on every node that may run it. Docker does not create it, as `docker run -v` would.

## Failed: it started, and exited

A typo in the command:

```console runnable
$ docker service create -d -q --name typo busybox slep 1000 >/dev/null; sleep 8; docker service ps --no-trunc --format '{{.Name}} {{.CurrentState}} | {{.Error}}' typo | head -3
typo.1 Ready 2 seconds ago |
typo.1 Failed 2 seconds ago | "starting container failed: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "slep": executable file not found in $PATH"
typo.1 Failed 7 seconds ago | "starting container failed: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "slep": executable file not found in $PATH"
```

- **`Failed`**, not `Rejected`: the container was created, so the task got as far as starting it.
- **`starting container failed: … exec: "slep": executable file not found in $PATH`**: runc could not find `slep` in the image.

A program that exits with an error:

```console runnable
$ docker service create -d -q --name worker --replicas 2 busybox sh -c '[ -n "$QUEUE_URL" ] || { echo "error: QUEUE_URL is not set" >&2; exit 1; }; echo "connected to $QUEUE_URL"; exec sleep 86400' >/dev/null; sleep 15; docker service ls --filter name=worker; docker service ps --format '{{.Name}} {{.Node}} {{.DesiredState}} {{.CurrentState}} | {{.Error}}' worker
ID             NAME      MODE         REPLICAS   IMAGE            PORTS
wmbjs24v54bb   worker    replicated   0/2        busybox:latest
worker.1 node1 Ready Ready 3 seconds ago |
worker.1 node2 Shutdown Failed 4 seconds ago | "task: non-zero exit (1)"
worker.1 node2 Shutdown Failed 9 seconds ago | "task: non-zero exit (1)"
worker.1 node2 Shutdown Failed 14 seconds ago | "task: non-zero exit (1)"
worker.2 node2 Ready Ready 3 seconds ago |
worker.2 node1 Shutdown Failed 4 seconds ago | "task: non-zero exit (1)"
worker.2 node1 Shutdown Failed 9 seconds ago | "task: non-zero exit (1)"
worker.2 node1 Shutdown Failed 14 seconds ago | "task: non-zero exit (1)"
```

- **`0/2`**, and **`task: non-zero exit (1)`** five seconds apart, on both slots.
- **`Ready Ready`**: the next try of each slot.

The executor turns the exit code into that error (`controller.go`):

```go
type exitError struct {
	code  int
	cause error
}

func (e *exitError) Error() string {
	if e.cause != nil {
		return fmt.Sprintf("task: non-zero exit (%v): %v", e.code, e.cause)
	}

	return fmt.Sprintf("task: non-zero exit (%v)", e.code)
}
```

- **`task: non-zero exit (%v)`**: the exit code, and a cause only if the executor knows one. Why the program exited is not something the swarm knows: that is in its logs.

## The logs

`docker service logs` runs on a manager and gathers what every task printed, on every node, including the tasks that already failed:

```console runnable
$ docker service logs worker 2>&1 | head -4; docker service logs --no-task-ids --tail 2 worker 2>&1; docker service logs -t --tail 1 --no-trunc worker 2>&1; docker service logs --raw --tail 2 worker 2>&1; docker service logs --details --tail 1 worker 2>&1; docker service logs $(docker service ps -q worker | head -1) 2>&1 | head -2
worker.2.xecqk59lg5c3@node1    | error: QUEUE_URL is not set
worker.2.1mndyfk0v2po@node1    | error: QUEUE_URL is not set
worker.2.ksmfd4465cz9@node1    | error: QUEUE_URL is not set
worker.1.c3xpjoscz76q@node2    | error: QUEUE_URL is not set
worker.2@node1    | error: QUEUE_URL is not set
worker.2@node1    | error: QUEUE_URL is not set
worker.2@node1    | error: QUEUE_URL is not set
worker.1@node2    | error: QUEUE_URL is not set
worker.1@node2    | error: QUEUE_URL is not set
worker.1@node2    | error: QUEUE_URL is not set
2026-10-05T21:58:00.353468459Z worker.2.1mndyfk0v2pofagp5j650msz8@node1    | error: QUEUE_URL is not set
2026-10-05T21:58:11.003513547Z worker.2.xecqk59lg5c3fwsx8ueyivmk2@node1    | error: QUEUE_URL is not set
2026-10-05T21:58:05.662518087Z worker.2.ksmfd4465cz9o8emov00zsi17@node1    | error: QUEUE_URL is not set
2026-10-05T21:58:00.353070376Z worker.1.nncgtzllawudkddksecenuk24@node2    | error: QUEUE_URL is not set
2026-10-05T21:58:05.661611837Z worker.1.pesddtywzfdqgdz4uz1r1pww5@node2    | error: QUEUE_URL is not set
2026-10-05T21:58:11.001592756Z worker.1.c3xpjoscz76qy0qmbhuszqldv@node2    | error: QUEUE_URL is not set
error: QUEUE_URL is not set
error: QUEUE_URL is not set
error: QUEUE_URL is not set
error: QUEUE_URL is not set
error: QUEUE_URL is not set
error: QUEUE_URL is not set
worker.2.1mndyfk0v2po@node1    |  error: QUEUE_URL is not set
worker.2.xecqk59lg5c3@node1    |  error: QUEUE_URL is not set
worker.2.ksmfd4465cz9@node1    |  error: QUEUE_URL is not set
worker.1.pesddtywzfdq@node2    |  error: QUEUE_URL is not set
worker.1.c3xpjoscz76q@node2    |  error: QUEUE_URL is not set
worker.1.nncgtzllawud@node2    |  error: QUEUE_URL is not set
```

- **`worker.2.xecqk59lg5c3@node1    | error: QUEUE_URL is not set`**: the task's name (`worker.2`), the first 12 characters of the task ID, `@` the node, then the line. Each try is its own task, with its own ID.
- **`--no-task-ids`**: **`worker.2@node1`**, the slot and the node only.
- **`--tail 2`**: six lines, not two. The count is per task: there were six tasks, each with one line.
- **`-t`**: **`2026-10-05T21:58:00.353468459Z`**, the time each line was written, in UTC, padded to nine digits. The lines are not sorted by time across tasks: they arrive as each node sends them. **`--no-trunc`** shows whole task IDs.
- **`--raw`**: the lines alone, with no prefix at all.
- **`--details`**: an extra space after the `|`: the details of these lines, empty here (more on this below).
- And nothing from the last command: `docker service ps -q worker | head -1` gave the newest task of `worker.1`, not started yet, so there was nothing to show.

A task ID instead of a service shows one task only:

```console runnable
$ t=$(docker service ps -q -f desired-state=shutdown worker | head -1); echo $t; docker service ps -f id=$t --format '{{.Name}} {{.Node}} {{.CurrentState}}' worker; docker service logs $t
1fzvqo3d9f32hz9xwcamjvo9r
worker.1 node1 Failed 1 second ago
worker.1.1fzvqo3d9f32@node1    | error: QUEUE_URL is not set
```

- **`1fzvqo3d9f32…`**: a task that has shut down: `-f desired-state=shutdown`.
- **`worker.1 node1 Failed 1 second ago`**: `-f id=` picks that task out of the list.
- **`worker.1.1fzvqo3d9f32@node1    | error: QUEUE_URL is not set`**: its one line.

The logs named the missing variable. The fix, and the logs after it:

```console runnable
$ docker service update -d -q --env-add QUEUE_URL=redis://queue:6379 worker >/dev/null; sleep 10; docker service ls --filter name=worker; docker service logs --no-task-ids worker 2>&1 | sort | uniq -c
ID             NAME      MODE         REPLICAS   IMAGE            PORTS
wrrm8d5avem7   worker    replicated   2/2        busybox:latest
      1 worker.1@node1    | connected to redis://queue:6379
      3 worker.1@node1    | error: QUEUE_URL is not set
      1 worker.2@node2    | connected to redis://queue:6379
      2 worker.2@node2    | error: QUEUE_URL is not set
      1 worker.2@node3    | error: QUEUE_URL is not set
```

- **`2/2`**.
- **`connected to redis://queue:6379`**, once per slot: the new tasks.
- **`error: QUEUE_URL is not set`**: three times for `worker.1` on node1, and three for `worker.2`, twice on node2 and once on node3. These are the failed tasks the swarm still keeps, logs and all. `sort | uniq -c` counts identical lines.

From the docs: "This command is only functional for services that are started with the `json-file` or `journald` logging driver." The other options:

| Option | Does |
| --- | --- |
| `-f`, `--follow` | keeps streaming new lines |
| `--since` | lines after a time: RFC 3339, a Unix timestamp, or a duration such as `10m` |
| `-n`, `--tail` | the last lines of each task, `all` by default |
| `-t`, `--timestamps` | the time of each line |
| `--no-task-ids`, `--no-resolve`, `--no-trunc` | shorter, raw or longer names and IDs |
| `--raw` | no prefix |
| `--details` | the extra attributes from `--log-opt` |

`--details`, from the docs, "will add on extra attributes, such as environment variables and labels, provided to `--log-opt` when creating the service". A label passed on to the logs, first without a log driver, then with one:

```console runnable
$ docker service create -d -q --name det --container-label team=blue --log-opt labels=team busybox sh -c 'echo hello; exec sleep 1000' >/dev/null; sleep 5; docker service logs --details det; docker service logs --raw --details det; docker service logs --no-task-ids det
det.1.yggpvlunj782@node1    |  hello
com.docker.swarm.node.id=qx9ftchxb07a5gplejr92smrv,com.docker.swarm.service.id=yibyapm618nycwslc5zmdl26b,com.docker.swarm.task.id=yggpvlunj782yjmrvjvokwq9j hello
det.1@node1    | hello
```

- **`det.1.yggp…@node1    |  hello`**: the details are empty, so only the extra space shows.
- **`com.docker.swarm.node.id=…,com.docker.swarm.service.id=…,com.docker.swarm.task.id=… hello`**: with `--raw`, the details are printed as they come. The three swarm IDs are all there is; without `--raw`, the CLI turns them into the `det.1.yggp…@node1` prefix.
- **`det.1@node1    | hello`**: `--no-task-ids`, for comparison.

There is no `team=blue`. The service never got the option:

```console runnable
$ docker service create -d -q --name det --container-label team=blue --log-opt labels=team busybox sh -c 'echo hello; exec sleep 1000' >/dev/null; docker service inspect -f '{{json .Spec.TaskTemplate.LogDriver}}' det; docker service create -d -q --name det2 --container-label team=blue --log-driver json-file --log-opt labels=team busybox sh -c 'echo hello; exec sleep 1000' >/dev/null; docker service inspect -f '{{json .Spec.TaskTemplate.LogDriver}}' det2; sleep 5; docker service logs --details det2
null
{"Name":"json-file","Options":{"labels":"team"}}
det2.1.a3blk6fhvuv5@node2    | team=blue hello
```

- **`null`**: `.Spec.TaskTemplate.LogDriver` of `det`. The `--log-opt` was dropped.
- **`{"Name":"json-file","Options":{"labels":"team"}}`**: with `--log-driver json-file` as well, it is kept.
- **`team=blue hello`**: and `--details` shows the label.

From the source, docker/cli `cli/command/service/opts.go`:

```go
func (ldo *logDriverOptions) toLogDriver() *swarm.Driver {
	if ldo.name == "" {
		return nil
	}

	// set the log driver only if specified.
	return &swarm.Driver{
		Name:    ldo.name,
		Options: opts.ConvertKVStringsToMap(ldo.opts.GetSlice()),
	}
}
```

- **`if ldo.name == ""`** then **`return nil`**: with no `--log-driver`, the CLI sends no log driver at all, and the `--log-opt` values go with it, without a word. Name the driver whenever you set its options.

## Task names and filters

```console runnable
$ docker service ps --format '{{.ID}} {{.Name}} {{.DesiredState}}' w; docker service ps -f name=w.1 --format '{{.ID}} {{.Name}} {{.DesiredState}}' w; docker service ps -f name=w --format '{{.ID}} {{.Name}}' w | wc -l; docker inspect -f '{{.Name}}|{{.Slot}}' $(docker service ps -q w)
k5vbsoqw9qqv w.1 Ready
ktvsief10m3w w.1 Shutdown
kd7hks1l1gti w.1 Shutdown
z5g0bkqtrk1z w.1 Shutdown
d4n2qk8ltilk w.2 Ready
lj45xa658b6o w.2 Shutdown
0ha02jhq3gx8 w.2 Shutdown
z8opyp9tfu0p w.2 Shutdown
k5vbsoqw9qqv w.1 Ready
ktvsief10m3w w.1 Shutdown
kd7hks1l1gti w.1 Shutdown
z5g0bkqtrk1z w.1 Shutdown
8
|1
|1
|1
|1
|2
|2
|2
|2
```

- **`w.1`**, **`w.2`**: four tasks per slot: the try waiting in `Ready`, and the three before it.
- **`-f name=w.1`**: the four tasks of slot 1.
- **`8`**: `-f name=w` matches the start of a name, so every task of `w`.
- **`|1`**, **`|2`**: `.Name` is empty, and `.Slot` is the number. A task has no name of its own: `docker service ps` shows the service's name and the slot, and the swarm matches `name=` against `w.1.<task ID>`.

The other filters: `id=`, `node=` (a name or an ID), `label=`, and `desired-state=` with `running`, `shutdown` or `accepted`.

## Complete, and the restart policy

A task that exits 0 is `Complete`. By default it is restarted all the same:

```console runnable
$ docker service create -d -q --name once busybox echo done >/dev/null; sleep 12; docker service ls --filter name=once; docker service ps --format '{{.Name}} {{.DesiredState}} {{.CurrentState}}' once; docker service update -d -q --restart-condition on-failure once >/dev/null; sleep 12; docker service ls --filter name=once; docker service ps --format '{{.Name}} {{.DesiredState}} {{.CurrentState}}' once
ID             NAME      MODE         REPLICAS   IMAGE            PORTS
7nc8pzg6ickr   once      replicated   0/1        busybox:latest
once.1 Ready Ready less than a second ago
once.1 Shutdown Complete 1 second ago
once.1 Shutdown Complete 6 seconds ago
once.1 Shutdown Complete 11 seconds ago
ID             NAME      MODE         REPLICAS   IMAGE            PORTS
7nc8pzg6ickr   once      replicated   0/1        busybox:latest
once.1 Shutdown Complete 11 seconds ago
once.1 Shutdown Shutdown 11 seconds ago
once.1 Shutdown Complete 13 seconds ago
once.1 Shutdown Complete 18 seconds ago
once.1 Shutdown Complete 23 seconds ago
```

- **`0/1`**: `echo done` ends at once, so the service never has a running task.
- **`Complete`** every five seconds, with **`Ready`** waiting: the default restart condition is `any`.
- After **`--restart-condition on-failure`**: **`Shutdown Shutdown`** for the try that was waiting, one more **`Complete`**, and nothing after it. The service stays at `0/1`, and no new task comes.

A cap on the tries:

```console runnable
$ docker service create -d -q --name flaky --restart-max-attempts 2 --restart-delay 1s busybox false >/dev/null; sleep 20; docker service ls --filter name=flaky; docker service ps --format '{{.Name}} {{.DesiredState}} {{.CurrentState}} | {{.Error}}' flaky; docker service inspect -f '{{json .Spec.TaskTemplate.RestartPolicy}}' flaky
ID             NAME      MODE         REPLICAS   IMAGE            PORTS
vth9512t2ljn   flaky     replicated   0/1        busybox:latest
flaky.1 Shutdown Failed 17 seconds ago | "task: non-zero exit (1)"
flaky.1 Shutdown Failed 18 seconds ago | "task: non-zero exit (1)"
flaky.1 Shutdown Failed 19 seconds ago | "task: non-zero exit (1)"
{"Condition":"any","Delay":1000000000,"MaxAttempts":2}
```

- **`Failed`** three times, a second apart (`--restart-delay 1s`), then nothing.
- **`{"Condition":"any","Delay":1000000000,"MaxAttempts":2}`**: the policy as stored, the delay in nanoseconds. `MaxAttempts` counts **restarts**: the first try and two more.

How the restart supervisor decides (from swarmkit `manager/orchestrator/restart/restart.go`):

```go
func (r *Supervisor) shouldRestart(ctx context.Context, t *api.Task, service *api.Service) bool {
	// TODO(aluzzardi): This function should not depend on `service`.
	// There are 3 possible restart policies.
	switch orchestrator.RestartCondition(t) {
	case api.RestartOnAny:
		// we will be restarting, we just need to do a few more checks.
		// however, if the task belongs to a job, then we will treat
		// RestartOnAny the same as RestartOnFailure, as it would be
		// nonsensical to restart completed jobs.
		if orchestrator.IsReplicatedJob(service) || orchestrator.IsGlobalJob(service) {
			// it'd be nice to put a fallthrough here, but we can't fallthrough
			// from inside of an if statement.
			if t.Status.State == api.TaskStateCompleted {
				return false
			}
		}
	case api.RestartOnFailure:
		// we won't restart if the task is in TaskStateCompleted, as this is a
		// not a failed state -- it indicates that the task exited with 0
		if t.Status.State == api.TaskStateCompleted {
			return false
		}
	case api.RestartOnNone:
		// RestartOnNone means we just don't restart, ever
		return false
	}

	if t.Spec.Restart == nil || t.Spec.Restart.MaxAttempts == 0 {
		return true
	}

	instanceTuple := orchestrator.SlotTuple{
		Slot:      t.Slot,
		ServiceID: t.ServiceID,
	}

	// Slot is not meaningful for "global" tasks, so they need to be
	// indexed by NodeID.
	if orchestrator.IsGlobalService(service) {
		instanceTuple.NodeID = t.NodeID
	}

	r.mu.Lock()
	defer r.mu.Unlock()

	restartInfo := r.historyByService[t.ServiceID][instanceTuple]
	if restartInfo == nil || (t.SpecVersion != nil && *t.SpecVersion != restartInfo.specVersion) {
		return true
	}

	if t.Spec.Restart.Window == nil || (t.Spec.Restart.Window.Seconds == 0 && t.Spec.Restart.Window.Nanos == 0) {
		return restartInfo.totalRestarts < t.Spec.Restart.MaxAttempts
	}
```

- **`RestartOnAny`**: restart, except a completed task of a **job** (jobs are the services lesson).
- **`RestartOnFailure`**: no restart when the task is **`TaskStateCompleted`**: the `once` service above.
- **`RestartOnNone`**: never.
- **`MaxAttempts == 0`**: the default, no limit.
- **`r.historyByService`**: the count lives in the leader's memory. A new leader starts counting from zero.
- **`*t.SpecVersion != restartInfo.specVersion`**: so does any update of the service.
- **`Window`**: without `--restart-window`, every restart counts. With one, the rest of the function counts only recent ones: its comment reads "Disregard any restarts that happened before the lookback window".

## Health checks

A task with a health check is not `Running` until the check passes:

```console runnable
$ docker service create -d -q --name sick --health-cmd false --health-interval 2s --health-retries 2 nginx:alpine >/dev/null; sleep 3; docker service ps --format '{{.Name}} {{.DesiredState}} {{.CurrentState}}' sick; sleep 12; docker service ps --no-trunc --format '{{.Name}} {{.DesiredState}} {{.CurrentState}} | {{.Error}}' sick | head -3
sick.1 Running Starting 2 seconds ago
sick.1 Ready Ready less than a second ago |
sick.1 Shutdown Complete 1 second ago |
sick.1 Shutdown Complete 10 seconds ago |
```

- **`Running Starting 2 seconds ago`**: desired `Running`, current `Starting`, while the check has not passed yet.
- Then **`Complete`**, with no error, every ten seconds or so: `--health-cmd false` never passes, and the task is replaced.

`Complete` for an unhealthy container is surprising. What happened on the node, with a check that fails for a reason:

```console runnable
$ docker service create -d -q --name sick --health-cmd 'wget -qO- http://localhost:81/' --health-interval 2s --health-retries 2 nginx:alpine >/dev/null; sleep 15; docker service ps --no-trunc --format '{{.Name}} {{.Node}} {{.DesiredState}} {{.CurrentState}} | {{.Error}}' sick | head -3
sick.1 node1 Ready Ready less than a second ago |
sick.1 node2 Shutdown Complete less than a second ago |
sick.1 node1 Shutdown Complete 10 seconds ago |
```

- **`Complete`**, no error, again.

```console runnable
$ t=$(docker service ps -q -f desired-state=shutdown sick | head -1); n=$(docker node inspect -f '{{.Description.Hostname}}' $(docker inspect -f '{{.NodeID}}' $t)); c=$(docker inspect -f '{{.Status.ContainerStatus.ContainerID}}' $t); echo $n; ssh -n $n "docker inspect -f '{{.State.Status}} exit={{.State.ExitCode}} {{.State.Health.Status}} streak={{.State.Health.FailingStreak}}' $c; docker inspect -f '{{(index .State.Health.Log 0).ExitCode}} {{(index .State.Health.Log 0).Output}}' $c; docker inspect -f '{{.Config.StopSignal}}' $c"
node2
exited exit=0 unhealthy streak=2
1 wget: can't connect to remote host: Connection refused

SIGQUIT
```

- **`node2`**: where the newest stopped task ran.
- **`exited exit=0 unhealthy streak=2`**: the container exited with 0, after two failed checks in a row (`--health-retries 2`).
- **`1 wget: can't connect to remote host: Connection refused`**: the check's exit code and output. Nothing listens on port 81. The container stays on its node for as long as the swarm keeps the task, and its health log is the place to look.
- **`SIGQUIT`**: the stop signal from the nginx image. nginx stops cleanly on it, and exits 0.

Why that hides the cause (from `daemon/cluster/executor/container/controller.go`, in `Start`):

```go
	// wait for container to be healthy
	eventq := r.adapter.events(ctx)

	var healthErr error
	for {
		select {
		case event := <-eventq:
			if !r.matchevent(event) {
				continue
			}

			switch event.Action {
			case events.ActionDie: // exit on terminal events
				if ctr, err := r.adapter.inspect(ctx); err != nil {
					return errors.Wrap(err, "die event received")
				} else if ctr.State.ExitCode != 0 {
					return &exitError{code: ctr.State.ExitCode, cause: healthErr}
				}

				return nil
			case events.ActionDestroy:
				// If we get here, something has gone wrong but we want to exit
				// and report anyways.
				return ErrContainerDestroyed
			case events.ActionHealthStatusUnhealthy:
				// in this case, we stop the container and report unhealthy status
				if err := r.Shutdown(ctx); err != nil {
					return errors.Wrap(err, "unhealthy container shutdown failed")
				}
				// set health check error, and wait for container to fully exit ("die" event)
				healthErr = ErrContainerUnhealthy
			case events.ActionHealthStatusHealthy:
				if err := r.adapter.activateServiceBinding(); err != nil {
					log.G(ctx).WithError(err).Errorf("failed to activate service binding for container %s after healthy event", r.adapter.container.name())
					return err
				}
				return nil
			default:
				// TODO(thaJeztah): make switch exhaustive
			}
		case <-ctx.Done():
			return ctx.Err()
		case <-r.closed:
			return r.err
		}
	}
```

- **`ActionHealthStatusUnhealthy`**: the executor stops the container, and keeps **`ErrContainerUnhealthy`** for later.
- **`ActionDie`**: when it exits, the cause is reported only **`if ctr.State.ExitCode != 0`**. With 0, **`return nil`**: no error, and the task ends `Complete`.
- **`ActionHealthStatusHealthy`**: only now is the task added to the service's virtual IP (**`activateServiceBinding`**): a task gets no traffic before its check passes.

A program that does not exit on the stop signal, like `sleep` as PID 1, which ignores SIGTERM:

```console runnable
$ docker service create -d -q --name stuck --health-cmd false --health-interval 2s --health-retries 2 --stop-grace-period 2s busybox sleep 1000 >/dev/null; sleep 18; docker service ps --no-trunc --format '{{.Name}} {{.DesiredState}} {{.CurrentState}} | {{.Error}}' stuck | head -3
stuck.1 Ready Assigned less than a second ago |
stuck.1 Shutdown Failed less than a second ago | "task: non-zero exit (137): dockerexec: unhealthy container"
stuck.1 Shutdown Failed 11 seconds ago | "task: non-zero exit (137): dockerexec: unhealthy container"
```

- **`task: non-zero exit (137): dockerexec: unhealthy container`**: killed after `--stop-grace-period 2s`, so exit 137, and now the cause is reported with it.
- **`Ready Assigned`**: the next try, already on a node.

## Running, but not answering

`2/2` says the containers run, not that they serve anything:

```console runnable
$ docker service create -d -q --name shopfront --replicas 2 --publish 8090:8080 nginx:alpine >/dev/null; sleep 8; docker service ls --filter name=shopfront; wget -qO- -T 3 http://node1:8090; echo "wget: exit $?"; docker service inspect --pretty shopfront | sed -n '/^Ports:/,$p'
ID             NAME        MODE         REPLICAS   IMAGE          PORTS
69oc2t96hjhp   shopfront   replicated   2/2        nginx:alpine   *:8090->8080/tcp
wget: can't connect to remote host (172.19.0.3): Connection refused
wget: exit 1
Ports:
 PublishedPort = 8090
  Protocol = tcp
  TargetPort = 8080
  PublishMode = ingress
```

- **`2/2`** and **`*:8090->8080/tcp`**: port 8090 on every node goes to port 8080 in a task.
- **`Connection refused`** from node1's own address: the routing mesh took the connection to a task, where nothing listens on 8080. nginx listens on 80. A refusal means the path works up to the container; a timeout would point at networks or firewalls instead.
- **`TargetPort = 8080`**, **`PublishMode = ingress`**: the same, from `--pretty`.

## Fix in place

Fix a service with `docker service update`, rather than removing and creating it again. The service keeps its ID, its virtual IP and its task history, the update rolls out like any other, and `docker service rollback` can undo it. Most settings have an `-add` and a `-rm` option. Ports, the wrong way and the right way:

```console runnable
$ docker service create -d -q --name shopfront --publish 8090:8080 nginx:alpine >/dev/null; sleep 3; docker service update -d -q --publish-rm 8090 --publish-add 8090:80 shopfront; docker service inspect -f '{{json .Spec.EndpointSpec.Ports}}' shopfront; docker service update -d -q --publish-rm 8080 --publish-add 8090:80 shopfront; docker service inspect -f '{{json .Spec.EndpointSpec.Ports}}' shopfront
Error response from daemon: rpc error: code = InvalidArgument desc = EndpointSpec: duplicate published ports provided
[{"Protocol":"tcp","TargetPort":8080,"PublishedPort":8090,"PublishMode":"ingress"}]
shopfront
[{"Protocol":"tcp","TargetPort":80,"PublishedPort":8090,"PublishMode":"ingress"}]
```

- **`duplicate published ports provided`**: `--publish-rm 8090` removed nothing, so the new `8090:80` collided with the old `8090:8080`.
- **`"TargetPort":8080`**: unchanged.
- **`--publish-rm 8080`**: the **target** port works. **`shopfront`** is printed (the update's `-q` only quiets the progress), and the port now goes to **`"TargetPort":80`**.

The original shopfront, fixed the same way:

```console runnable
$ docker service update -d -q --publish-rm 8080 --publish-add 8090:80 shopfront >/dev/null; sleep 8; docker service inspect -f '{{json .Spec.EndpointSpec.Ports}}' shopfront; wget -qO- -T 3 http://node1:8090 | grep '<title>'
[{"Protocol":"tcp","TargetPort":80,"PublishedPort":8090,"PublishMode":"ingress"}]
<title>Welcome to nginx!</title>
```

- **`<title>Welcome to nginx!</title>`**: through port 8090 of node1.

| Fix | Options |
| --- | --- |
| a constraint | `--constraint-rm node.labels.teir==backend --constraint-add node.labels.tier==backend` |
| an environment variable | `--env-add QUEUE_URL=redis://queue:6379`, `--env-rm` |
| a published port | `--publish-rm 8080 --publish-add 8090:80` |
| a mount | `--mount-rm /data --mount-add type=volume,source=data,target=/data` |
| the image | `--image nginx:alpine` |
| the restart policy | `--restart-condition`, `--restart-max-attempts`, `--restart-delay`, `--restart-window` |
| nothing, just new tasks | `--force` |

### What each `-rm` matches on

`--publish-rm` taking the **target** port rather than the published one is not a quirk of ports.
Every `-rm` option keys on something, and that something is not always what the matching `-add`
took. Each row below was measured the same way: add two values, remove one, read the spec back.

| Options | `-add` takes | `-rm` matches on |
| --- | --- | --- |
| `--host-add`, `--host-rm` | `host:ip` | `host:ip` or `host` alone - both work |
| `--sysctl-add`, `--sysctl-rm` | `key=value` | `key=value` or `key` alone - both work |
| `--ulimit-add`, `--ulimit-rm` | `name=soft:hard` | `name=soft:hard` or `name` alone - both work |
| `--dns-option-add`, `--dns-option-rm` | `option:value` | `option:value` only; the option alone removes nothing |
| `--container-label-add`, `--container-label-rm` | `key=value` | `key` only; `key=value` removes nothing |
| `--label-add`, `--label-rm` | `key=value` | `key` only; `key=value` removes nothing |
| `--generic-resource-add`, `--generic-resource-rm` | `kind=value` | `kind` only; `kind=value` is an error at exit 1 |
| `--dns-add`, `--dns-rm` | one nameserver | that address |
| `--dns-search-add`, `--dns-search-rm` | one search domain | that domain |
| `--group-add`, `--group-rm` | one supplementary group | that group |
| `--network-add`, `--network-rm` | a network name | the name or the full network ID |
| `--publish-add`, `--publish-rm` | `published:target` | the **target** port |

The label rows are the ones that bite, because `key=value` is the obvious guess - it mirrors the
`-add` - and it fails without saying anything:

```console runnable
$ docker service update -d --container-label-add cl1=one --container-label-add cl2=two arm >/dev/null; docker service inspect arm -f '{{json .Spec.TaskTemplate.ContainerSpec.Labels}}'
{"cl1":"one","cl2":"two"}
$ docker service update -d --container-label-rm 'cl1=one' arm >/dev/null; echo "exit=$?"; docker service inspect arm -f '{{json .Spec.TaskTemplate.ContainerSpec.Labels}}'
exit=0
{"cl1":"one","cl2":"two"}
$ docker service update -d --container-label-rm 'cl1' arm >/dev/null; echo "exit=$?"; docker service inspect arm -f '{{json .Spec.TaskTemplate.ContainerSpec.Labels}}'
exit=0
{"cl2":"two"}
```

Exit 0 both times. The first did nothing, the second worked, and nothing in the output separates
them. That is the general rule worth carrying away: **a `-rm` that matches nothing is a silent
success**, even for a value that was never there:

```console runnable
$ docker service update -d --host-rm nosuch.test arm; echo "exit=$?"
arm
exit=0
```

`--network-rm` is the one exception, because it has to resolve the network before it can look for
it in the spec:

```console runnable
$ docker service update -d --network-rm nosuchnet arm; echo "exit=$?"
Error response from daemon: network nosuchnet not found
exit=1
```

So an exit status will not tell you that a removal missed. Read the spec back after any `-rm` -
which is what every example in this section does, and why.


## The swarm's events

`docker events` on a manager reports services, nodes, secrets, configs and networks of the swarm, besides this node's own containers:

```console runnable
$ s=$(date +%s); docker service update -d -q --force shopfront >/dev/null; sleep 15; docker events --since $s --until $(date +%s) -f type=service -f service=shopfront --format '{{.Action}} {{json .Actor.Attributes}}'
update {"name":"shopfront"}
update {"name":"shopfront"}
update {"name":"shopfront","updatestate.new":"updating"}
update {"name":"shopfront"}
update {"name":"shopfront","updatestate.new":"updating"}
update {"name":"shopfront","updatestate.new":"completed","updatestate.old":"updating"}
```

- **`update {"name":"shopfront"}`**: each change to the service's record is an `update` event.
- **`"updatestate.new":"updating"`**: the rolling update started. The same state can be reported more than once.
- **`"updatestate.new":"completed","updatestate.old":"updating"`**: and finished.
- `-f type=service -f service=shopfront`: one service. `--since` and `--until` bound the time, so the command ends instead of following.

Container events are each daemon's own: the containers of node2's tasks show up in `docker events` on node2.

## From a task to its container

When the swarm's view is not enough, go to the container itself:

```console runnable
$ t=$(docker service ps -q -f desired-state=running worker | head -1); n=$(docker inspect -f '{{.NodeID}}' $t); c=$(docker inspect -f '{{.Status.ContainerStatus.ContainerID}}' $t); h=$(docker node inspect -f '{{.Description.Hostname}}' $n); echo "$h ${c:0:12}"; ssh -n $h docker ps --filter id=$c --format '{{.Names}}'; ssh -n $h "docker inspect -f '{{json .Config.Labels}}' $c"
node1 56a88f0a69d9
worker.1.rwip2g9ujox55e1l2mli4frzz
{"com.docker.swarm.node.id":"uv4fccg3znpp0vzfaa4fu9u2e","com.docker.swarm.service.id":"wrrm8d5avem7kbcaozor6zd4n","com.docker.swarm.service.name":"worker","com.docker.swarm.task":"","com.docker.swarm.task.id":"rwip2g9ujox55e1l2mli4frzz","com.docker.swarm.task.name":"worker.1.rwip2g9ujox55e1l2mli4frzz"}
```

- **`node1 56a88f0a69d9`**: from the task, its node (`.NodeID`, then the node's hostname) and its container (`.Status.ContainerStatus.ContainerID`).
- **`worker.1.rwip2g9ujox55e1l2mli4frzz`**: the container's name on that node: the slot, then the whole task ID.
- **`com.docker.swarm.service.name`**, **`com.docker.swarm.task.id`** and the rest: the labels every task's container carries. `docker ps --filter label=com.docker.swarm.service.name=worker` on a node lists that service's containers there.

From there, it is the single-host toolbox: `docker inspect`, `docker logs`, `docker exec`, `docker stats`.

## The task states

From the docs, every state a task goes through, in order. A task never goes back:

| State | Meaning |
| --- | --- |
| `NEW` | The task was initialized. |
| `PENDING` | Resources for the task were allocated. |
| `ASSIGNED` | Docker assigned the task to nodes. |
| `ACCEPTED` | The task was accepted by a worker node. If a worker node rejects the task, the state changes to `REJECTED`. |
| `READY` | The worker node is ready to start the task. |
| `PREPARING` | Docker is preparing the task. |
| `STARTING` | Docker is starting the task. |
| `RUNNING` | The task is executing. |
| `COMPLETE` | The task exited without an error code. |
| `FAILED` | The task exited with an error code. |
| `SHUTDOWN` | Docker requested the task to shut down. |
| `REJECTED` | The worker node rejected the task. |
| `ORPHANED` | The node was down for too long. |
| `REMOVE` | The task is not terminal but the associated service was removed or scaled down. |

And what this lesson found behind each:

| Seen | Cause | Look at |
| --- | --- | --- |
| `Pending`, `no suitable node (…)` | no node passes the filters | the explanation: constraints, resources, the per-node limit, availability |
| `Rejected` | the node could not prepare it: the pull, a mount, the container's creation | the error, in full with `--no-trunc` |
| `Failed`, `starting container failed` | the program could not start | the error |
| `Failed`, `task: non-zero exit (n)` | the program exited with an error | `docker service logs` |
| `Failed`, `… dockerexec: unhealthy container` | killed for failing its health check | the health log on its node |
| `Complete`, no error | exited with 0, on its own or after failing a health check | the restart condition, and the health log |
| `Starting`, for long | the health check has not passed yet | the health log on its node |
| `Running`, but no answer | the wrong port, network or address | `docker service inspect --pretty` |

```quiz
id: failed-next
question: "A task keeps ending in `Failed` with `task: non-zero exit (1)`. What do you run next?"
options:
  - text: "`docker service logs` on the service"
    correct: true
  - text: "`docker node ls`"
    why: "The task got a node and ran there. The nodes are fine."
  - text: "`docker service ps --no-trunc` again"
    why: "The error is already whole: the exit code is all the swarm knows."
  - text: "`docker service update --force`"
    why: "New tasks of the same program exit the same way."
explain: The error only has the exit code. What the program printed before exiting is in its logs, which `docker service logs` gathers from every node.
```

```quiz
id: complete-unhealthy
question: An nginx service's tasks end in `Complete` every few seconds, with no error. What is the likely cause?
options:
  - text: The health check fails, and nginx exits cleanly when stopped
    correct: true
  - text: nginx crashes
    why: "A crash exits with a non-zero code, and the task would be `Failed`."
  - text: The image cannot be pulled
    why: "Then the tasks would be `Rejected`, and never start."
  - text: The restart condition is `none`
    why: "Then there would be no new tasks at all after the first."
explain: An unhealthy container is stopped; when it exits with 0, the swarm reports `Complete` and drops the health error. The container's health log, on its node, says what failed.
```

```command
id: ps-no-trunc
question: Show every task of the service `api` with its full, untruncated error.
accept: [docker service ps --no-trunc api]
pattern: '^docker service ps --no-trunc api$'
placeholder: docker service ps …
```

```mistakes
- **Reading truncated errors.** `docker service ps` cuts the error column. Add `--no-trunc`.
- **Looking only on node1.** `docker ps` shows this node's containers. The failing task may be on node3: `docker service ps` says where.
- **Fixing the nodes to match a typo.** A constraint on `teir` is fixed in the service, not by adding a `teir` label to a node.
- **Recreating instead of updating.** Removing a service throws away its history, the trail that explains the failure.
- **Trusting `2/2`.** Running tasks can still serve nothing. Test the service from outside, as a user would.
- **Taking `Complete` for success.** A task that exits 0 is `Complete`, and so is an nginx stopped for failing its health check. Read the health log.
- **`--log-opt` without `--log-driver`.** The CLI drops the options without a word.
- **`--publish-rm` with the published port.** It takes the target port, the one inside the container.
- **A bind mount source on one node only.** Every node that may run the task needs it; Docker does not create it in a service.
- **Expecting `--restart-max-attempts` to survive a new leader or an update.** The count lives in the leader's memory and restarts with each new version of the service.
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

```task
id: fix-image
title: Rejected everywhere
goal: |
  The service **ghost** has never run a task. Find out why, and fix it so it runs `nginx:alpine`.
hints:
  - "`docker service ps --no-trunc ghost`"
  - "`--image` changes the image of a service."
setup: |
  @include shared/cluster.sh
  docker service rm ghost >/dev/null 2>&1
  docker service create -d -q --name ghost localhost:5000/nope:1 >/dev/null 2>&1
checks:
  - name: ghost runs nginx:alpine
    run: docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}' ghost
    match: '^nginx:alpine(@sha256:[0-9a-f]{64})?$'
  - name: ghost runs 1 of 1
    run: docker service ls --filter name=ghost --format '{{.Replicas}}'
    expect: 1/1
    within: 40
solution: |
  docker service ps --no-trunc ghost
  docker service update --image nginx:alpine ghost
```

```task
id: fix-health
title: Never healthy
goal: |
  The service **api** runs nginx, and its tasks keep ending in `Complete`, with no error. Find out why, and fix the service, keeping a health check, so its task stays `Running`.
hints:
  - "`docker service inspect --pretty api` shows the health check. Which port does nginx listen on?"
  - "On the task's node, `docker inspect` on the stopped container shows its health log."
  - "`--health-cmd` replaces the check."
setup: |
  @include shared/cluster.sh
  docker service rm api >/dev/null 2>&1
  docker service create -d -q --name api --health-cmd 'wget -qO- http://localhost:81/' --health-interval 2s --health-retries 2 nginx:alpine >/dev/null
checks:
  - name: api still has a health check of its own
    run: docker service inspect -f '{{join .Spec.TaskTemplate.ContainerSpec.Healthcheck.Test " "}}' api
    match: 'CMD-SHELL .+'
  - name: api runs 1 of 1
    run: docker service ls --filter name=api --format '{{.Replicas}}'
    expect: 1/1
    within: 40
  - name: Its task is running
    run: docker service ps api -f desired-state=running --format '{{.CurrentState}}' | cut -d' ' -f1
    expect: Running
    within: 40
solution: docker service update --health-cmd 'wget -qO- http://localhost/' api
```
