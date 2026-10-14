---
id: services-and-tasks
title: Services, tasks and scaling
summary: On a swarm you stop starting containers and start declaring services. A service says what to run and how many copies; the swarm turns it into tasks, places them on nodes and replaces any that die. Create a replicated service and read every line of its tasks, logs and records, scale it up and down, run a global service, replicated and global jobs, and watch restart policies, healthchecks and task history at work.
minutes: 35
objectives:
  - Create a replicated service and read `docker service ls`, `docker service ps`, `docker service inspect` and `docker service logs`
  - Explain how services, tasks, slots and containers relate, and why the image is pinned to a digest with platform rules
  - Scale a service up and down and predict which tasks a scale-down removes
  - Run global services, replicated jobs with a concurrency limit, and global jobs with templates
  - Set restart conditions, delays and attempt limits, and read failures from healthchecks and the task history
sources:
  - title: "Deploy services to a swarm"
    url: https://docs.docker.com/engine/swarm/services/
  - title: "How services work"
    url: https://docs.docker.com/engine/swarm/how-swarm-mode-works/services/
  - title: "docker service create"
    url: https://docs.docker.com/reference/cli/docker/service/create/
  - title: "docker service scale"
    url: https://docs.docker.com/reference/cli/docker/service/scale/
  - title: "docker service logs"
    url: https://docs.docker.com/reference/cli/docker/service/logs/
resources:
  - title: "docker service ps"
    url: https://docs.docker.com/reference/cli/docker/service/ps/
    kind: reference
    note: "Filters and formats for the task list, including desired-state."
  - title: "Deploy a service to the swarm"
    url: https://docs.docker.com/engine/swarm/swarm-tutorial/deploy-service/
    kind: guide
    note: "The official tutorial for the same steps, with its follow-ups on scaling and deleting."
  - title: "SwarmKit: the replicated orchestrator"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/vendor/github.com/moby/swarmkit/v2/manager/orchestrator/replicated/services.go
    kind: reference
    note: "Scaling up and down, and the order in which tasks are removed."
  - title: "SwarmKit: the restart supervisor"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/vendor/github.com/moby/swarmkit/v2/manager/orchestrator/restart/restart.go
    kind: reference
    note: "Restart conditions, delays, attempts and windows."
---

## From containers to services

`docker run` starts one container on one Engine and then forgets about it. On a swarm you create a **service** on a manager, and the swarm keeps it running. Every task in this lesson starts from the three-node swarm of *Build a swarm*:

```console runnable
$ docker service create --name web --replicas 3 --publish 8080:80 nginx:alpine | uniq
85yd81nj7fo7bwks1zxosz255
overall progress: 0 out of 3 tasks
1/3:
2/3:
3/3:
overall progress: 0 out of 3 tasks
overall progress: 3 out of 3 tasks
verify: Waiting 5 seconds to verify that tasks are stable...
verify: Waiting 4 seconds to verify that tasks are stable...
verify: Waiting 3 seconds to verify that tasks are stable...
verify: Waiting 2 seconds to verify that tasks are stable...
verify: Waiting 1 seconds to verify that tasks are stable...
verify: Service 85yd81nj7fo7bwks1zxosz255 converged
```

- **`85yd81nj7fo7bwks1zxosz255`**: the new service's ID, printed first.
- **`overall progress: 0 out of 3 tasks`**, then **`3 out of 3 tasks`**: the CLI follows the service until every task runs. In a terminal it draws one progress bar per task, the empty **`1/3:`** lines here; without one it repeats every line, and `uniq` drops the repeats.
- **`verify: Waiting 5 seconds to verify that tasks are stable...`**: running is not enough. The CLI waits until the tasks have stayed up for the service's update monitoring period, `--update-monitor`, 5 s by default, before **`Service … converged`**. If a task fails in that time, it starts over.
- `-d` (`--detach`) returns right after the ID, without waiting. Scripts and these lessons use it when nothing needs watching.

That last point has a sharp edge: a service whose tasks keep failing **never** converges, so the restart loop and the verify loop chase each other and the command waits for as long as you let it. The service itself is created before any of the waiting starts — the ID is printed first — so the wait buys you nothing you cannot read afterwards with `docker service ps`. Use `-d` whenever you expect the tasks to fail, as the last task of this lesson does, or you will be reaching for `Ctrl-C` to get your prompt back.

The two commands you will run most:

```console runnable
$ docker service ls; docker service ps web
ID             NAME      MODE         REPLICAS   IMAGE          PORTS
85yd81nj7fo7   web       replicated   3/3        nginx:alpine   *:8080->80/tcp
ID             NAME      IMAGE          NODE      DESIRED STATE   CURRENT STATE           ERROR     PORTS
ojf6bfczhhz7   web.1     nginx:alpine   node2     Running         Running 5 seconds ago
sgn2bdcu1vqe   web.2     nginx:alpine   node3     Running         Running 5 seconds ago
t49t07aubkyq   web.3     nginx:alpine   node1     Running         Running 5 seconds ago
```

- `docker service ls`: one line per service. **`MODE replicated`**, **`REPLICAS 3/3`**: three tasks running out of three wanted. **`PORTS *:8080->80/tcp`**: port 8080 on every node, to port 80 in the tasks (*The routing mesh and overlay networks*).
- `docker service ps web`: one line per **task**. **`NAME web.1`** to **`web.3`**, each on its own **`NODE`**, with a **`DESIRED STATE`**, what the swarm wants, and a **`CURRENT STATE`**, what the node reports. **`ERROR`** is empty while all is well.

```diagram service-tasks
A service is the desired state; the orchestrator keeps one task per slot, the scheduler assigns it to a node, and the node runs it as a container.
```

Three words, three levels:

- A **service** is the desired state: which image, how many replicas, which ports, which settings. It lives in the managers' Raft store.
- A **task** is one slot of the service, `web.1` to `web.3`, assigned to one node by the scheduler. A task never moves: when one fails, the swarm creates a **new** task, with a new ID, in the same slot.
- A **container** is what a task runs on its node.

The scheduler spread the three tasks over the three nodes. It ranks the nodes for each task by how many tasks of the same service they already run, then by how many tasks they run in total, after skipping nodes where this service failed five times in the last five minutes (from the source, swarmkit `manager/scheduler/scheduler.go`):

```go
	nodeLess := func(a *NodeInfo, b *NodeInfo) bool {
		// If either node has at least maxFailures recent failures,
		// that's the deciding factor.
		recentFailuresA := a.countRecentFailures(now, t)
		recentFailuresB := b.countRecentFailures(now, t)

		if recentFailuresA >= maxFailures || recentFailuresB >= maxFailures {
			if recentFailuresA > recentFailuresB {
				return false
			}
			if recentFailuresB > recentFailuresA {
				return true
			}
		}

		tasksByServiceA := a.ActiveTasksCountByService[t.ServiceID]
		tasksByServiceB := b.ActiveTasksCountByService[t.ServiceID]

		if tasksByServiceA < tasksByServiceB {
			return true
		}
		if tasksByServiceA > tasksByServiceB {
			return false
		}

		// Total number of tasks breaks ties.
		return a.ActiveTasksCount < b.ActiveTasksCount
	}
```

```quiz
id: task-level
question: Which of these lives in the managers' Raft store and survives a worker dying?
options:
  - text: The service, with its image, replica count and settings
    correct: true
  - text: The containers on that worker
    why: "Containers live on their node and die with it."
  - text: The worker's image cache
    why: "Each node keeps its own images."
  - text: The container logs on that worker
    why: "Logs stay on the node that wrote them."
explain: The service definition is the desired state. The swarm compares it with what runs and creates tasks to close the gap.
```

## Look inside

```console runnable
$ docker service inspect --pretty web

ID:		85yd81nj7fo7bwks1zxosz255
Name:		web
Service Mode:	Replicated
 Replicas:	3
Placement:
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
Ports:
 PublishedPort = 8080
  Protocol = tcp
  TargetPort = 80
  PublishMode = ingress
```

- **`Service Mode: Replicated`**, **`Replicas: 3`**.
- **`Placement:`** empty: no constraints, every node may run a task ([[swarm-operations]]).
- **`UpdateConfig`** and **`RollbackConfig`**: how a change rolls out and back, one task at a time, pausing on failure, watching each for 5 s, stopping the old task first (*Registries, rolling updates and rollbacks*).
- **`Image: nginx:alpine@sha256:df22…`**: the tag you gave, **pinned to a digest**.
- **`Endpoint Mode: vip`**, and the port: **`PublishedPort = 8080`**, **`TargetPort = 80`**, **`PublishMode = ingress`** (*The routing mesh and overlay networks*).

```console runnable
$ docker service inspect web -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}'; docker service inspect web -f '{{range .Spec.TaskTemplate.Placement.Platforms}}{{.OS}}/{{.Architecture}} {{end}}'
nginx:alpine@sha256:df221db836e1754089190208cee7eeda94f233197056426eda74a43ab1abeac2
linux/amd64 linux/ linux/arm64 linux/386 linux/ppc64le linux/riscv64 linux/s390x
```

- When you create a service, the CLI asks the registry for the tag's digest and stores **`nginx:alpine@sha256:df22…`**. Every node then pulls exactly the same image, even if someone pushes a new `nginx:alpine` in between. `--no-resolve-image` keeps the bare tag.
- **`linux/amd64 linux/ linux/arm64 linux/386 …`**: the platforms the image's index lists, stored as placement rules, so tasks go only to nodes that can run the image.

The client builds that list from the index, and two entries are missing on purpose (from the source, moby `client/service_create.go`):

```go
		for _, p := range distributionInspect.Platforms {
			// skip attestations and other data included in the manifest index.
			if p.OS == "unknown" || p.Architecture == "unknown" {
				continue
			}
			// clear architecture field for arm. This is a temporary patch to address
			// https://github.com/moby/swarmkit/issues/2294. The issue is that while
			// image manifests report "arm" as the architecture, the node reports
			// something like "armv7l" (includes the variant), which causes arm images
			// to stop working with swarm mode. This patch removes the architecture
			// constraint for arm images to ensure tasks get scheduled.
			arch := p.Architecture
			if strings.EqualFold(arch, "arm") {
				arch = ""
			}
			platform := swarm.Platform{
				Architecture: arch,
				OS:           p.OS,
			}
```

- The index of `nginx:alpine` has 16 entries: eight platforms, each with an attestation manifest whose platform is `unknown/unknown`. Those are skipped.
- **`linux/`** is `linux/arm` with the architecture cleared: nodes report `armv7l` while images say `arm`, so an `arm` rule would match no node. Both arm variants, `v6` and `v7`, become this one `linux/`, and the duplicate is dropped.

A node whose platform matches no entry gets no task, which is how a mixed `amd64` and `arm64` swarm runs a multi-platform image ([[multi-platform-and-cache]]).

A task has its own ID and record, and `docker inspect` reads it:

```console runnable
$ t=$(docker service ps -q web -f node=node2); docker inspect $t -f 'id={{.ID}} slot={{.Slot}} node={{.NodeID}}'; docker inspect $t -f 'desired={{.DesiredState}} state={{.Status.State}} message={{.Status.Message}}'; docker inspect $t -f '{{.Status.ContainerStatus.ContainerID}}' | cut -c1-12
id=ojf6bfczhhz7g60ypcqyjdho1 slot=1 node=u296socn7sddz91hibdrswew8
desired=running state=running message=started
0f91ac17b112
```

- **`slot=1`**: the slot it fills, **`node=u296socn…`**: node2's ID.
- **`desired=running state=running message=started`**: what the managers want, and what the node did last.
- **`0f91ac17b112`**: the container that runs it, from `.Status.ContainerStatus`.

On node2 that container is an ordinary one:

```console runnable
$ ssh -n node2 "docker ps --format '{{.ID}} {{.Names}} {{.Image}}'"; ssh -n node2 "docker inspect -f '{{json .Config.Labels}}' \$(docker ps -q)" | jq -S 'with_entries(select(.key | startswith("com.docker.swarm")))'
0f91ac17b112 web.1.ojf6bfczhhz7g60ypcqyjdho1 nginx:alpine
{
  "com.docker.swarm.node.id": "u296socn7sddz91hibdrswew8",
  "com.docker.swarm.service.id": "85yd81nj7fo7bwks1zxosz255",
  "com.docker.swarm.service.name": "web",
  "com.docker.swarm.task": "",
  "com.docker.swarm.task.id": "ojf6bfczhhz7g60ypcqyjdho1",
  "com.docker.swarm.task.name": "web.1.ojf6bfczhhz7g60ypcqyjdho1"
}
```

- **`web.1.ojf6bfczhhz7g60ypcqyjdho1`**: the container is named service, slot and task ID.
- **`com.docker.swarm.*`** labels name its node, service and task. `docker ps --filter label=com.docker.swarm.service.name=web` finds a service's containers on one node.

### Logs from every node

`docker service logs` collects the output of every task, wherever it runs. Three requests to node1's port 8080 went to three different tasks:

```console runnable
$ for i in 1 2 3; do wget -qO /dev/null http://node1:8080/; done; docker service logs --tail 1 web
web.2.sgn2bdcu1vqe@node3    | 10.0.0.2 - - [05/Oct/2026:18:40:49 +0000] "GET / HTTP/1.1" 200 896 "-" "Wget" "-"
web.3.t49t07aubkyq@node1    | 10.0.0.2 - - [05/Oct/2026:18:40:49 +0000] "GET / HTTP/1.1" 200 896 "-" "Wget" "-"
web.1.ojf6bfczhhz7@node2    | 10.0.0.2 - - [05/Oct/2026:18:40:49 +0000] "GET / HTTP/1.1" 200 896 "-" "Wget" "-"
```

- **`web.2.sgn2bdcu1vqe@node3    |`**: each line is prefixed with the task name, a short task ID, and the node.
- Three requests, three tasks, one per node: the routing mesh balances them.
- **`10.0.0.2`**: the client address nginx sees, an address on the `ingress` network, not node1's. *The routing mesh and overlay networks* explains why.

```console runnable
$ docker service logs --tail 1 --raw web; docker service logs --tail 1 --no-task-ids --no-resolve web
10.0.0.2 - - [05/Oct/2026:18:40:49 +0000] "GET / HTTP/1.1" 200 896 "-" "Wget" "-"
10.0.0.2 - - [05/Oct/2026:18:40:49 +0000] "GET / HTTP/1.1" 200 896 "-" "Wget" "-"
10.0.0.2 - - [05/Oct/2026:18:40:49 +0000] "GET / HTTP/1.1" 200 896 "-" "Wget" "-"
85yd81nj7fo7bwks1zxosz255.3@yc35e8w3rbgmrvgz1rg59imdx    | 10.0.0.2 - - [05/Oct/2026:18:40:49 +0000] "GET / HTTP/1.1" 200 896 "-" "Wget" "-"
85yd81nj7fo7bwks1zxosz255.1@u296socn7sddz91hibdrswew8    | 10.0.0.2 - - [05/Oct/2026:18:40:49 +0000] "GET / HTTP/1.1" 200 896 "-" "Wget" "-"
85yd81nj7fo7bwks1zxosz255.2@egelkkljkmvmcp26rhu2stovi    | 10.0.0.2 - - [05/Oct/2026:18:40:49 +0000] "GET / HTTP/1.1" 200 896 "-" "Wget" "-"
```

- **`--raw`** drops the prefixes, for piping into other tools.
- **`--no-task-ids --no-resolve`**: no task IDs, and the service and nodes by ID instead of name: **`85yd81nj7fo7….3@yc35e8w3…`**.

It also takes `-f`, `--since`, `--until`, `--tail` and `-t` like `docker logs` ([[debugging]]). Each node reads its own containers' logs, so the logging driver matters (from the docs):

> This command is only functional for services that are started with the `json-file` or `journald` logging driver.

## Scale

```console runnable
$ docker service scale web=5 | uniq
web scaled to 5
overall progress: 0 out of 5 tasks
1/5:
2/5:
3/5:
4/5:
5/5:
overall progress: 3 out of 5 tasks
overall progress: 5 out of 5 tasks
verify: Waiting 6 seconds to verify that tasks are stable...
verify: Waiting 5 seconds to verify that tasks are stable...
verify: Waiting 4 seconds to verify that tasks are stable...
verify: Waiting 3 seconds to verify that tasks are stable...
verify: Waiting 2 seconds to verify that tasks are stable...
verify: Waiting 1 seconds to verify that tasks are stable...
verify: Service web converged
```

- **`web scaled to 5`**, then progress for all five slots: `docker service scale` changes the desired replica count and follows the service like a create.
- **`Waiting 6 seconds`**: with a 5 s monitoring period. The CLI rounds up by adding one second to what is left (from the source, docker/cli `cli/command/service/progress/progress.go`):

```go
			wait := monitor - time.Since(convergedAt)
			if wait >= 0 {
				_ = progressOut.WriteProgress(progress.Progress{
					// Ideally this would have no ID, but
					// the progress rendering code behaves
					// poorly on an "action" with no ID. It
					// returns the cursor to the beginning
					// of the line, so the first character
					// may be difficult to read. Then the
					// output is overwritten by the shell
					// prompt when the command finishes.
					ID:     "verify",
					Action: fmt.Sprintf("Waiting %d seconds to verify that tasks are stable...", wait/time.Second+1),
```

```console runnable
$ docker service ps web --format '{{.Name}} {{.Node}} {{.CurrentState}}'
web.1 node2 Running 11 seconds ago
web.2 node3 Running 11 seconds ago
web.3 node1 Running 11 seconds ago
web.4 node1 Running 5 seconds ago
web.5 node3 Running 5 seconds ago
```

- **`web.4 node1`** and **`web.5 node3`**: two new slots, on two of the nodes that each already ran one task. The first three are untouched.

Scaling down picks which tasks go:

```console runnable
$ docker service scale -d web=2; sleep 3; docker service ps web --format '{{.Name}} {{.Node}} {{.DesiredState}} {{.CurrentState}}'
web scaled to 2
web.1 node2 Running Running 14 seconds ago
web.2 node3 Running Running 14 seconds ago
web.3 node1 Remove Running 2 seconds ago
web.4 node1 Remove Running 2 seconds ago
web.5 node3 Remove Running 2 seconds ago
```

- **`-d`** returns at once, so the shutdown is visible.
- **`web.3`**, **`web.4`**, **`web.5`**: **`DESIRED STATE Remove`**, still **`Running`** for a moment. The node stops them and the managers delete the tasks; they do not stay as history.
- **`web.1`** on node2 and **`web.2`** on node3 stay.

The orchestrator ranks the tasks, keeps the first and removes the rest (from the source, swarmkit `manager/orchestrator/replicated/services.go`):

```go

		// Preferentially remove tasks on the nodes that have the most
		// copies of this service, to leave a more balanced result.

		// First sort tasks such that tasks which are currently running
		// (in terms of observed state) appear before non-running tasks.
		// This will cause us to prefer to remove non-running tasks, all
		// other things being equal in terms of node balance.

		sort.Sort(slotsByRunningState(slotsSlice))

		// Assign each task an index that counts it as the nth copy of
		// of the service on its node (1, 2, 3, ...), and sort the
```

- First, running tasks rank before the rest, and lower slots before higher ones. A slot that is not running is removed first.
- Then each task gets a count: the first, second, third copy of the service on its node, in that order. Tasks are ranked by that count, and the first two are kept.
- Here: web.1 on node2, web.2 on node3 and web.3 on node1 were first copies, and web.4 on node1 and web.5 on node3 second copies. The two second copies went, and one of the three first copies, web.3. The service ends up one task per node, not two on one node.

The slot order is on purpose (from the source, swarmkit `slot.go`): "the master task of a stateful service is usually in a low numbered Slot".

`docker service update --replicas` does the same as `scale`, with every other `update` option beside it:

```console runnable
$ docker service update -d --replicas 3 web; docker service inspect web -f '{{.Spec.Mode.Replicated.Replicas}}'; sleep 3; docker service ps web -f desired-state=running --format '{{.Name}} {{.Node}}'
web
3
web.1 node2
web.2 node3
web.3 node1
```

- **`web`**: `update -d` prints the service name.
- **`3`**: the new desired count, and three running tasks, one per node again: the new web.3 went to node1, the node with none.

```command
id: scale-cmd
question: Scale the service `api` to 4 replicas with `docker service scale`.
accept: [docker service scale api=4]
pattern: '^docker service scale api=4$'
placeholder: docker service …
```

`docker service scale web=3 api=2` scales several services in one command.

## One task per node: global services

A **global** service runs exactly one task on every node, including nodes that join later. It fits agents every machine needs: log shippers, monitoring exporters, security scanners.

```console runnable
$ docker service create -d --name agent --mode global busybox sleep 86400; sleep 4; docker service ls; docker service ps agent --format '{{.Name}} {{.Node}} {{.CurrentState}}'
wmvd9i37jvckh62hrcmt98352
ID             NAME      MODE         REPLICAS   IMAGE            PORTS
wmvd9i37jvck   agent     global       3/3        busybox:latest
85yd81nj7fo7   web       replicated   3/3        nginx:alpine     *:8080->80/tcp
agent.egelkkljkmvmcp26rhu2stovi node3 Running 3 seconds ago
agent.u296socn7sddz91hibdrswew8 node2 Running 3 seconds ago
agent.yc35e8w3rbgmrvgz1rg59imdx node1 Running 3 seconds ago
```

- **`MODE global`**, **`REPLICAS 3/3`**: one per node, three nodes.
- **`agent.egelkkljkmvmcp26rhu2stovi`**: global tasks have no slot number. They are named after the **node ID** instead.
- **`busybox:latest`**: no tag given, so the client added `:latest` before anything else, in `imageWithTagString` of the same `service_create.go`. The `IMAGE` column never shows the digest; `inspect` does.

A global service has no replica count to set or scale:

```console runnable
$ docker service create --name bad --mode global --replicas 2 busybox sleep 86400; docker service scale agent=2
replicas can only be used with replicated or replicated-job mode
agent: scale can only be used with replicated or replicated-job mode
```

```quiz
id: global-new-node
question: A global service runs on three nodes, and a fourth node joins the swarm. What happens?
options:
  - text: The swarm starts a task of it on the new node
    correct: true
  - text: Nothing until you scale it to 4
    why: "A global service cannot be scaled."
  - text: One of the three tasks moves to the new node
    why: "Tasks never move."
  - text: The service must be recreated
    why: "Global services follow the node list by themselves."
explain: Global means one task on every available node that the placement rules allow, now and later.
```

## Jobs: tasks that finish

Services run forever. A **job** runs to completion: a database migration, a batch import, a cleanup. There are two modes (from the docs): "When a Task belonging to a job exits successfully (return value 0), the Task is marked as "Completed", and is not run again."

**`replicated-job`** runs a number of tasks in total, `--replicas`, with at most `--max-concurrent` at a time:

```console runnable
$ docker service create --name migrate --mode replicated-job --replicas 4 --max-concurrent 2 busybox sh -c 'sleep 2; echo migrated' | uniq
do1wtmjp8j4oj9dql8g1ak91w
active tasks: 0 out of 2 tasks
1/4:
2/4:
3/4:
4/4:
active tasks: 2 out of 2 tasks
active tasks: 0 out of 0 tasks
job complete
```

- **`active tasks: 0 out of 2 tasks`**: the progress counts the tasks running now against `--max-concurrent`, **2**.
- **`1/4:`** to **`4/4:`**: one line per completion.
- **`job complete`**: all four exited 0. The CLI waits for that instead of a monitoring period.

```console runnable
$ docker service ls --filter name=migrate; docker service ps migrate --format '{{.Name}} {{.Node}} {{.DesiredState}} {{.CurrentState}}'
ID             NAME      MODE             REPLICAS              IMAGE            PORTS
do1wtmjp8j4o   migrate   replicated job   0/2 (4/4 completed)   busybox:latest
migrate.1 node3 Complete Complete 2 seconds ago
migrate.2 node2 Complete Complete less than a second ago
migrate.3 node1 Complete Complete less than a second ago
migrate.yc35e8w3rbgmrvgz1rg59imdx node1 Complete Complete 2 seconds ago
```

- **`MODE replicated job`**, **`REPLICAS 0/2 (4/4 completed)`**: none running out of two at a time, and four completions out of four.
- Every task is **`Complete`**, desired and current.
- **`migrate.yc35e8w3…`**: one task is named after a **node ID**, like a global task. Replicated jobs number their slots from **0** (from the source, swarmkit `manager/orchestrator/jobs/replicated/reconciler.go`):

```go
	// for replicated jobs, each task will get a different slot number, so that
	// when the job has completed, there will be one Completed task in every
	// slot number [0, TotalCompletions-1].
```

and the name of a task in slot 0 falls back to the node ID (from the source, swarmkit `api/naming/naming.go`):

```go
	slot := fmt.Sprint(t.Slot)
	if slot == "" || t.Slot == 0 {
		// when no slot id is assigned, we assume that this is node-bound task.
		slot = t.NodeID
	}

	// fallback to service.instance.id.
	return fmt.Sprintf("%s.%s.%s", t.ServiceAnnotations.Name, slot, t.ID)
```

So four completions are slots 0 to 3, and they show as `migrate.<node ID>`, `migrate.1`, `migrate.2` and `migrate.3`.

**`global-job`** runs once on every node. `--hostname`, `--env` and `--mount` accept **templates**, filled in for each task:

```console runnable
$ docker service create -d --name prep --mode global-job --hostname '{{.Node.Hostname}}-{{.Task.Slot}}' busybox hostname; sleep 6; docker service logs --raw prep | sort; docker service ls --filter name=prep
vwm2l9xobfupu9t7yg2tm0pzs
node1-yc35e8w3rbgmrvgz1rg59imdx
node2-u296socn7sddz91hibdrswew8
node3-egelkkljkmvmcp26rhu2stovi
ID             NAME      MODE         REPLICAS              IMAGE            PORTS
vwm2l9xobfup   prep      global job   0/0 (3/3 completed)   busybox:latest
```

- **`node1-yc35e8w3…`**: `{{.Node.Hostname}}` is the node's hostname. `{{.Task.Slot}}` is the docs' "Task slot", but a global task has no slot, so it is the node ID (from the source, swarmkit `template/context.go`):

```go
	if t.Slot != 0 {
		ctx.Task.Slot = fmt.Sprint(t.Slot)
	} else {
		// fall back to node id for slot when there is no slot
		ctx.Task.Slot = t.NodeID
	}
```

- **`REPLICAS 0/0 (3/3 completed)`**: three nodes, three completions. A node that joins later runs the job too.

Jobs take no update or rollback settings, and they are never restarted once complete: for a job, `--restart-condition any` acts as `on-failure`. To run a job again, update it. Any update of a job, even `docker service update --force migrate` with nothing changed, starts a new **iteration** (from the source, swarmkit `manager/controlapi/service.go`):

```go

		// if the service has a JobStatus, that means it must be a Job, and we
		// should increment the JobIteration
		if service.JobStatus != nil {
			service.JobStatus.JobIteration.Index = service.JobStatus.JobIteration.Index + 1
			service.JobStatus.LastExecution = gogotypes.TimestampNow()
```

The tasks of the old iteration are removed, and a full set of new ones runs.

## Self-healing

A task whose container exits, for any reason, is replaced by a new task. Remove one of web's containers behind the swarm's back, on node2:

```console runnable
$ ssh -n node2 'docker rm -f $(docker ps -q --filter name=web.)'; sleep 8; docker service ps web
0f91ac17b112
ID             NAME        IMAGE          NODE      DESIRED STATE   CURRENT STATE            ERROR                         PORTS
7uy17hvzxzl8   web.1       nginx:alpine   node2     Running         Running 2 seconds ago
ojf6bfczhhz7    \_ web.1   nginx:alpine   node2     Shutdown        Failed 7 seconds ago     "task: non-zero exit (137)"
sgn2bdcu1vqe   web.2       nginx:alpine   node3     Running         Running 43 seconds ago
90x97p0d680s   web.3       nginx:alpine   node1     Running         Running 28 seconds ago
```

- **`0f91ac17b112`**: the container `docker rm -f` removed.
- **`ojf6bfczhhz7    \_ web.1`**: the old task, **`Shutdown`**, **`Failed 7 seconds ago`**, **`"task: non-zero exit (137)"`**: killed, as SIGKILL gives 137.
- **`7uy17hvzxzl8   web.1`**: a **new task**, new ID, same slot, same node, **`Running 2 seconds ago`**. It started 5 s after the failure: the restart delay.

The **restart policy** says when and how fast:

| Option | Default | |
| --- | --- | --- |
| `--restart-condition` | `any` | `none`, `on-failure` or `any` |
| `--restart-delay` | `5s` | wait before starting the replacement |
| `--restart-max-attempts` | `0`, unlimited | give up after this many restarts |
| `--restart-window` | `0`, forever | count the attempts within this window only |

A command that always fails, with a short delay and at most two restarts:

```console runnable
$ docker service create -d --name crash --restart-delay 2s --restart-max-attempts 2 busybox sh -c 'exit 3'; sleep 15; docker service ls --filter name=crash; docker service ps crash --format '{{.Name}} {{.Node}} {{.DesiredState}} {{.CurrentState}} {{.Error}}'
1uapq81ueywgkn0y5rf7ukezh
ID             NAME      MODE         REPLICAS   IMAGE            PORTS
1uapq81ueywg   crash     replicated   0/1        busybox:latest
crash.1 node3 Shutdown Failed 10 seconds ago "task: non-zero exit (3)"
crash.1 node3 Shutdown Failed 12 seconds ago "task: non-zero exit (3)"
crash.1 node1 Shutdown Failed 14 seconds ago "task: non-zero exit (3)"
```

- **`REPLICAS 0/1`**: nothing runs, and the swarm has stopped trying.
- Three tasks, all **`Failed`**, **`"task: non-zero exit (3)"`**: the first and two restarts, 2 s apart. They need not run on the same node: a replacement task is scheduled again.

The conditions (from the source, swarmkit `manager/orchestrator/restart/restart.go`):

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

```

- **`any`** restarts every task that ends, except a job's completed ones.
- **`on-failure`** does not restart a task that is `Complete`, one that exited 0.
- **`none`** never restarts.
- With **`MaxAttempts`** 0, there is no limit.

```console runnable
$ docker service create -d --name once --restart-condition none busybox true; docker service create -d --name tidy --restart-condition on-failure busybox true; sleep 6; docker service ps once tidy --format '{{.Name}} {{.DesiredState}} {{.CurrentState}}'; docker service ls --filter name=once --filter name=tidy
m1909n0rgo2b61yyg6la58xuu
1n1qqmr9am85tfyponhifl2fq
once.1 Shutdown Complete 6 seconds ago
tidy.1 Shutdown Complete 5 seconds ago
ID             NAME      MODE         REPLICAS   IMAGE            PORTS
m1909n0rgo2b   once      replicated   0/1        busybox:latest
1n1qqmr9am85   tidy      replicated   0/1        busybox:latest
```

- **`once.1`** and **`tidy.1`**: both **`Complete`**, both stay down, **`0/1`**. `none` never restarts; `on-failure` does not restart an exit 0. With `any`, the default, `busybox true` would restart every 5 s forever.

### Healthchecks

The swarm also replaces tasks whose healthcheck fails ([[production]]): plain Docker only reports `unhealthy`, a swarm stops the container and starts a new task.

```console runnable
$ docker service create -d --name sick --health-cmd false --health-interval 2s --health-retries 1 nginx:alpine; docker service create -d --name sick2 --health-cmd false --health-interval 2s --health-retries 1 --stop-grace-period 2s busybox sleep 86400; sleep 20; docker service ps --no-trunc sick sick2 --format '{{.Name}} {{.Node}} {{.DesiredState}} {{.CurrentState}} {{.Error}}'
yxsrre5o01x1g08fvvceg1s3r
rc55mj7ipqo9iwjoczil9w78w
sick2.1 node2 Running Starting 1 second ago
sick2.1 node2 Shutdown Failed 6 seconds ago "task: non-zero exit (137): dockerexec: unhealthy container"
sick2.1 node2 Shutdown Failed 15 seconds ago "task: non-zero exit (137): dockerexec: unhealthy container"
sick.1 node3 Ready Ready 3 seconds ago
sick.1 node1 Shutdown Complete 3 seconds ago
sick.1 node1 Shutdown Complete 10 seconds ago
sick.1 node3 Shutdown Complete 18 seconds ago
```

- **`sick2.1`**, from `busybox sleep`: **`Failed`**, **`"task: non-zero exit (137): dockerexec: unhealthy container"`**. `false` as the check, one retry, every 2 s: unhealthy after a few seconds, stopped, killed after the 2 s `--stop-grace-period` because `sleep` as PID 1 ignores SIGTERM, and replaced.
- **`sick.1`**, from nginx: replaced just as often, but **`Complete`**, with **no error**. nginx exits 0 on its stop signal.

The executor that runs swarm tasks on each node stops a container when it turns unhealthy, and blames the health check only if the exit code is not 0 (from the source, moby `daemon/cluster/executor/container/controller.go`):

```go
	healthErr := make(chan error, 1)
	go func() {
		ectx, cancel := context.WithCancel(ctx) // cancel event context on first event
		defer cancel()
		if err := r.checkHealth(ectx); errors.Is(err, ErrContainerUnhealthy) {
			healthErr <- ErrContainerUnhealthy
			if err := r.Shutdown(ectx); err != nil {
				log.G(ectx).WithError(err).Debug("shutdown failed on unhealthy")
			}
		}
	}()

	waitC, err := r.adapter.wait(ctx)
	if err != nil {
		return err
	}

	if status := <-waitC; status.ExitCode() != 0 {
		exitErr := &exitError{
			code: status.ExitCode(),
		}

		// Set the cause if it is knowable.
		select {
		case e := <-healthErr:
			exitErr.cause = e
		default:
			if status.Err() != nil {
				exitErr.cause = status.Err()
			}
		}

		return exitErr
```

So a program that exits cleanly when stopped leaves no trace of why in `docker service ps`: only `Complete` tasks, replaced again and again. When a service keeps cycling with no error, check its healthcheck.

### History

The failed tasks stay listed, but not forever:

```console runnable
$ docker service create -d --name flap --restart-delay 1s busybox sh -c 'sleep 1; exit 1'; sleep 30; docker service ps flap --format '{{.Name}} {{.DesiredState}}' | sort | uniq -c
rb5wek6akxyfpq7zdxub2zac6
      1 flap.1 Ready
      4 flap.1 Shutdown
```

- One task **`Ready`** to start, and **`4`** in **`Shutdown`**: five per slot, the **`Task History Retention Limit: 5`** of `docker info`, current task included.

```console runnable
$ docker swarm update --task-history-limit 2; sleep 10; docker service ps flap --format '{{.Name}} {{.DesiredState}}' | sort | uniq -c
Swarm updated.
      1 flap.1 Running
      1 flap.1 Shutdown
```

- **`--task-history-limit 2`**: the current task and **one** old one.

The task reaper deletes the oldest finished tasks of a slot, or, for global services, of a node, over the limit (from the source, swarmkit `manager/orchestrator/taskreaper/task_reaper.go`):

```go
			taskHistory := tr.taskHistory

			// If MaxAttempts is set, keep at least one more than
			// that number of tasks (this overrides TaskHistoryRetentionLimit).
			// This is necessary to reconstruct restart history when the orchestrator starts up.
			// TODO(aaronl): Consider hiding tasks beyond the normal
			// retention limit in the UI.
			// TODO(aaronl): There are some ways to cut down the
			// number of retained tasks at the cost of more
			// complexity:
			//   - Don't force retention of tasks with an older spec
			//     version.
			//   - Don't force retention of tasks outside of the
			//     time window configured for restart lookback.
			if service.Spec.Task.Restart != nil && service.Spec.Task.Restart.MaxAttempts > 0 {
				taskHistory = int64(service.Spec.Task.Restart.MaxAttempts) + 1
			}

			// Negative value for TaskHistoryRetentionLimit is an indication to never clean up task history.
			if taskHistory < 0 {
				delete(tr.dirty, dirty)
				continue
			}
```

- With **`--restart-max-attempts`**, it keeps that many plus one, whatever the limit, so the swarm can still count the attempts. crash kept three tasks: two attempts plus one.
- A **negative** limit keeps everything.

## Remove

```console runnable
$ docker service rm web agent migrate prep crash once tidy sick sick2 flap; docker service ls; s=$(date +%s); for n in node1 node2 node3; do until [ "$(ssh -n $n docker ps -aq | wc -l)" = 0 ]; do sleep 1; done; done; echo "no task containers left after $(( $(date +%s) - s )) s"
web
agent
migrate
prep
crash
once
tidy
sick
sick2
flap
ID        NAME      MODE      REPLICAS   IMAGE     PORTS
no task containers left after 12 s
```

- `docker service rm` prints each name and returns at once. The tasks' desired state becomes `Remove`, and each node stops and removes its containers: here, none were left after 12 s.

`docker service rm` stops tasks the way `docker stop` does: SIGTERM, or the image's stop signal, then SIGKILL after `--stop-grace-period`, 10 s by default.

```mistakes
- **Fixing tasks by hand.** `docker stop` or `docker rm` on a task's container only makes the swarm start another. Change the service instead: `docker service update` or `scale`.
- **Reading `docker ps` on one node** as if it showed the service. It shows only that node's containers; `docker service ps` shows every task.
- **Expecting a task to move.** A task is tied to its node for life. When a node goes down, the swarm starts **new** tasks elsewhere and the old ones stay in the history.
- **A one-shot command as a plain service.** With the default `--restart-condition any`, `busybox true` exits 0 and starts again every 5 s, forever. Make it a `replicated-job` or `global-job`.
- **Pushing a new image under the same tag** and waiting for the service to notice. The service is pinned to a digest. `docker service update --image nginx:alpine web` resolves the tag again: the CLI asks the registry only when `--image` is given.
- **Images built on one node.** `docker build` on node1 leaves the image on node1 only, and other nodes cannot start tasks from it. *Registries, rolling updates and rollbacks* puts images in a registry every node can reach.
- **A healthcheck that always fails** on a program that exits 0 when stopped. The tasks cycle with `Complete` and no error; check the healthcheck first.
```

## Practice

```task
id: web-service
title: A replicated web service
goal: Create a service **web** with **3 replicas** of `nginx:alpine`, publishing port **8080** to the container's port 80.
hints:
  - "The button below builds the three-node swarm if you do not have one."
  - "`--replicas` and `--publish` go before the image name."
setup: |
  @include shared/cluster.sh
checks:
  - name: web wants 3 replicas
    run: docker service inspect -f '{{.Spec.Mode.Replicated.Replicas}}' web
    expect: "3"
  - name: It runs nginx:alpine
    run: docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}' web
    match: 'nginx:alpine(@sha256:[0-9a-f]{64})?'
  - name: Port 8080 is published to 80
    run: docker service inspect -f '{{range .Endpoint.Ports}}{{.PublishedPort}}:{{.TargetPort}} {{end}}' web
    expect: "8080:80"
  - name: Three tasks run, one on each node
    run: docker service ps web -f desired-state=running --format '{{.Node}} {{.CurrentState}}' | grep Running | cut -d' ' -f1 | sort | tr '\n' ' '
    expect: node1 node2 node3
    within: 30
solution: docker service create --name web --replicas 3 --publish 8080:80 nginx:alpine
```

```task
id: scale-and-global
title: Scale up, and an agent on every node
goal: |
  Scale **web** to **5** replicas. Then create a **global** service **agent** from `busybox` running `sleep 86400`.
hints: ["`--mode global` makes a global service."]
setup: |
  @include shared/cluster.sh
  docker service inspect web >/dev/null 2>&1 || docker service create -q --name web --replicas 3 --publish 8080:80 nginx:alpine >/dev/null
checks:
  - name: web wants 5 replicas
    run: docker service inspect -f '{{.Spec.Mode.Replicated.Replicas}}' web
    expect: "5"
  - name: agent is a global service
    run: docker service inspect -f '{{if .Spec.Mode.Global}}global{{end}}' agent
    expect: global
  - name: agent runs once on every node
    run: docker service ps agent -f desired-state=running --format '{{.Node}} {{.CurrentState}}' | grep Running | cut -d' ' -f1 | sort | tr '\n' ' '
    expect: node1 node2 node3
    within: 30
solution: |
  docker service scale web=5
  docker service create --name agent --mode global busybox sleep 86400
```

```task
id: self-heal
title: Watch the swarm heal
goal: |
  On **node2**, remove one of web's containers with `docker rm -f`. Then, on node1, watch `docker service ps web` until the swarm has replaced it.
hints: ["On node2, `docker ps --filter name=web.` lists web's containers there."]
setup: |
  @include shared/cluster.sh
  docker service inspect web >/dev/null 2>&1 || docker service create -q --name web --replicas 3 --publish 8080:80 nginx:alpine >/dev/null
checks:
  - name: A task of web failed on node2
    run: docker service ps web -f desired-state=shutdown --format '{{.Node}} {{.CurrentState}}' | grep -c '^node2 Failed'
    match: '[1-9][0-9]*'
  - name: Every replica runs again
    run: docker service ls --filter name=web --format '{{.Name}} {{.Replicas}}' | grep '^web '
    match: 'web ([0-9]+)/\1'
    within: 30
solution: |
  ssh -n node2 'docker rm -f $(docker ps -q --filter name=web. | head -1)'
  sleep 8
  docker service ps web
```

```task
id: batch-job
title: A job that runs six times, two at a time
goal: |
  Create a **replicated job** named **batch** from `busybox` running `echo done`. It must complete **6** times in total, with at most **2** tasks running at once.
hints:
  - "`--mode replicated-job`; `--replicas` is the total."
  - "`--max-concurrent` limits how many run at once."
setup: |
  @include shared/cluster.sh
  docker service rm batch >/dev/null 2>&1 || true
checks:
  - name: batch is a replicated job of 6, 2 at a time
    run: docker service inspect -f '{{json .Spec.Mode}}' batch
    expect: '{"ReplicatedJob":{"MaxConcurrent":2,"TotalCompletions":6}}'
  - name: Six tasks completed
    run: docker service ps batch --format '{{.CurrentState}}' | grep -c '^Complete'
    expect: "6"
    within: 60
solution: docker service create --name batch --mode replicated-job --replicas 6 --max-concurrent 2 busybox echo done
```

```task
id: give-up
title: Stop retrying a broken service
goal: |
  Create a service **worker** from `busybox` running `sh -c 'exit 1'`. The swarm must restart it **only on failure**, wait **1 s** between attempts, and give up after **3** restarts.
hints:
  - "Three `--restart-…` options."
  - "Add `-d`: this service can never converge, so without it the command waits instead of returning."
  - "The first task plus three restarts make four failed tasks."
setup: |
  @include shared/cluster.sh
  docker service rm worker >/dev/null 2>&1 || true
checks:
  - name: The restart policy
    run: docker service inspect -f '{{.Spec.TaskTemplate.RestartPolicy.Condition}} {{.Spec.TaskTemplate.RestartPolicy.MaxAttempts}} {{.Spec.TaskTemplate.RestartPolicy.Delay}}' worker
    expect: on-failure 3 1s
  - name: Four tasks failed, and the swarm stopped
    run: docker service ps worker --format '{{.CurrentState}}' | grep -c '^Failed'
    expect: "4"
    within: 40
solution: docker service create -d --name worker --restart-condition on-failure --restart-delay 1s --restart-max-attempts 3 busybox sh -c 'exit 1'
```
