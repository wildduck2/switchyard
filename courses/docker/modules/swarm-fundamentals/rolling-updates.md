---
id: rolling-updates
title: Registries, rolling updates and rollbacks
summary: A new release on a swarm means every node needs the new image, and the old tasks must give way without the service going down. Run a registry inside the swarm and see what happens without one; read the update and rollback policies and which changes replace tasks; follow an update task by task, stop-first and start-first, gated by healthchecks; pause, roll back by hand and automatically, and avoid the traps of resuming and rolling back twice; and keep every node on one image with digests.
minutes: 47
objectives:
  - Run a registry as a service, and explain why every node must pull the image and what the swarm does when one cannot
  - Read and set a service's update and rollback policies, and predict which changes replace tasks
  - Follow a rolling update task by task, in stop-first and start-first order, gated by a healthcheck
  - Roll back by hand and automatically, tolerate failures, and resume a paused update without losing the previous spec
  - Keep every node on the same image by pinning a digest
sources:
  - title: "Apply rolling updates to a service"
    url: https://docs.docker.com/engine/swarm/swarm-tutorial/rolling-update/
  - title: "Deploy services to a swarm"
    url: https://docs.docker.com/engine/swarm/services/
  - title: "docker service update"
    url: https://docs.docker.com/reference/cli/docker/service/update/
  - title: "docker service rollback"
    url: https://docs.docker.com/reference/cli/docker/service/rollback/
  - title: "Deploy a registry server"
    url: https://distribution.github.io/distribution/about/deploying/
resources:
  - title: "swarmkit: manager/orchestrator/update/updater.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/vendor/github.com/moby/swarmkit/v2/manager/orchestrator/update/updater.go
    kind: reference
    note: "The rolling updater: batches, order, monitoring, pause and rollback."
  - title: "docker/cli: cli/command/service/update.go"
    url: https://github.com/docker/cli/blob/v29.8.1/cli/command/service/update.go
    kind: reference
    note: "The CLI side of updates and rollbacks, including the digest option it never sends."
  - title: "dockerd: insecure registries"
    url: https://docs.docker.com/reference/cli/dockerd/#insecure-registries
    kind: reference
    note: "Why 127.0.0.1 registries work over plain HTTP, and why nothing else should."
---
## Every node needs the image

A service's tasks run on whichever nodes the scheduler picks, and each of those nodes starts its container from its **own** image store. Build an image on node1, the manager:

```console runnable
$ mkdir -p /home/learner/lab/site/v1 && cd /home/learner/lab/site && printf "FROM nginx:alpine\nRUN echo v1 > /usr/share/nginx/html/index.html\n" > v1/Dockerfile && cat v1/Dockerfile && docker build -q -t 127.0.0.1:5000/site:1 v1
FROM nginx:alpine
RUN echo v1 > /usr/share/nginx/html/index.html
sha256:c21714872f0004e32875ab6e4de347e1b44dab4125508ebe06834f702facd4ca
```

- **`127.0.0.1:5000/site:1`**: the name says where the image will be pushed later, a registry on port 5000 of the local machine. Nothing is pushed yet: `docker build` stores the image only on node1.
- **`sha256:c2171487…`**: what `-q` prints instead of the build output, the image ID.

```console runnable
$ docker image ls 127.0.0.1:5000/site; ssh -n node2 docker image ls 127.0.0.1:5000/site
IMAGE                   ID             DISK USAGE   CONTENT SIZE   EXTRA
127.0.0.1:5000/site:1   c21714872f00         93MB         26.3MB
IMAGE   ID             DISK USAGE   CONTENT SIZE   EXTRA
```

node1 has it; node2's list is empty. Now create a service from it, with three replicas:

```console runnable
$ docker service create -d --name early --replicas 3 127.0.0.1:5000/site:1; sleep 15; docker service ls; docker service ps early --format '{{.Name}} {{.Node}} {{.CurrentState}} {{.Error}}' | head -8
image 127.0.0.1:5000/site:1 could not be accessed on a registry to record
its digest. Each node will access 127.0.0.1:5000/site:1 independently,
possibly leading to different nodes running different
versions of the image.

qa03ftfqond2tvw21a8ro7acl
ID             NAME      MODE         REPLICAS   IMAGE                   PORTS
qa03ftfqond2   early     replicated   1/3        127.0.0.1:5000/site:1
early.1 node1 Running 14 seconds ago
early.2 node3 Rejected 4 seconds ago "failed to resolve reference "…"
early.2 node2 Rejected 9 seconds ago "failed to resolve reference "…"
early.2 node2 Rejected 14 seconds ago "failed to resolve reference "…"
early.2 node2 Rejected 14 seconds ago "failed to resolve reference "…"
early.3 node2 Rejected 4 seconds ago "failed to resolve reference "…"
early.3 node3 Rejected 9 seconds ago "failed to resolve reference "…"
early.3 node3 Rejected 14 seconds ago "failed to resolve reference "…"
```

- **`image … could not be accessed on a registry to record its digest`**: a warning from the client. Before `docker service create` sends the service, the CLI asks the registry which digest the tag points to, so the service can be **pinned** to it (the next section). There is no registry at `127.0.0.1:5000` yet, so the client prints this (from the source, docker `client/service_create.go`) and sends the tag as it is:

```go
func digestWarning(image string) string {
	return fmt.Sprintf("image %s could not be accessed on a registry to record\nits digest. Each node will access %s independently,\npossibly leading to different nodes running different\nversions of the image.\n", image, image)
}
```

- **`REPLICAS 1/3`**: only one task runs.
- **`early.1 node1 Running`**: node1 has the image.
- **`Rejected … "failed to resolve reference "…"`**: node2 and node3 tried to pull the image, failed, and rejected their tasks. The `Error` column is cut short; the whole message comes later in this section. The managers kept trying again, on node2 and node3 each time.

Why did node1 run its task when it could not pull either? Every node tries to pull a tag, every time a task starts there, and only gives up when it has no copy at all (from the source, moby `daemon/cluster/executor/container/controller.go`):

```go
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
```

So node1 logs the failed pull and starts the container from its own copy; node2 and node3 have no copy, and the pull error becomes the task's error.

### A registry as a service

The fix is a **registry** every node can pull from. Run one in the swarm itself, from `registry:3`:

```console runnable
$ docker service create --name registry --publish 5000:5000 registry:3 | uniq; wget -qO- http://127.0.0.1:5000/v2/; echo; ssh -n node3 wget -qO- http://127.0.0.1:5000/v2/; echo
0vnvx41l24ol2zmk7cn1gpics
overall progress: 0 out of 1 tasks
1/1:
overall progress: 0 out of 1 tasks
overall progress: 1 out of 1 tasks
verify: Waiting 5 seconds to verify that tasks are stable...
verify: Waiting 4 seconds to verify that tasks are stable...
verify: Waiting 3 seconds to verify that tasks are stable...
verify: Waiting 2 seconds to verify that tasks are stable...
verify: Waiting 1 seconds to verify that tasks are stable...
verify: Service 0vnvx41l24ol2zmk7cn1gpics converged
{}
{}
```

- **`--publish 5000:5000`**: publishes the registry through the routing mesh (the previous lesson), so **every** node answers on port 5000, wherever the registry's one task runs.
- **`{}`** twice: the answer to `GET /v2/`, the registry API's version check, from node1 and from node3. Both reach the same registry.

And `127.0.0.1` is the address every node uses. *Registry TLS and authentication* in [[registries-and-distribution]] showed why that matters: the Engine talks plain HTTP only to registries in `127.0.0.0/8` and `::1`, and HTTPS to every other one. The same registry by name fails:

```console runnable
$ ssh -n node2 docker pull node1:5000/site:1
Error response from daemon: failed to resolve reference "node1:5000/site:1": failed to do request: Head "https://node1:5000/v2/site/manifests/1": http: server gave HTTP response to HTTPS client
```

- **`Head "https://node1:5000/v2/site/manifests/1"`**: node2 tried HTTPS, because `node1` is not a loopback address.
- **`http: server gave HTTP response to HTTPS client`**: the registry only speaks HTTP.

With a registry on `127.0.0.1:5000`, the image name already points at it, so push:

```console runnable
$ docker push 127.0.0.1:5000/site:1
The push refers to repository [127.0.0.1:5000/site]
44136fa355b3: Pushed
766d3311d5df: Pushed
ccea4a153c59: Pushed
bc862a9910f5: Pushed
2316bca8b527: Pushed
858f76146c12: Pushed
a9986cd6f37d: Pushed
943c389642fa: Pushed
d766d06974fa: Pushed
e86222d9729a: Pushed
1efec2485f45: Pushed
1: digest: sha256:c21714872f0004e32875ab6e4de347e1b44dab4125508ebe06834f702facd4ca size: 856
```

- **11 layers `Pushed`**: `nginx:alpine`'s layers plus the one the `RUN` line made.
- **`1: digest: sha256:c21714872f…`**: the tag `1` and the digest of what was pushed, the same `sha256:c2171487…` the build printed. With the containerd image store, an image ID is the digest of its manifest or index ([[storage]]).

The `early` service fixes itself: the managers keep replacing rejected tasks, and the next pulls on node2 and node3 now work. Twelve seconds later:

```console runnable
$ sleep 12; docker service ps early -f desired-state=running --format '{{.Name}} {{.Node}} {{.CurrentState}}'; docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}' early; docker service rm early
early.1 node1 Running 33 seconds ago
early.2 node1 Running 8 seconds ago
early.3 node1 Running 8 seconds ago
127.0.0.1:5000/site:1
early
```

All three tasks run, **all on node1**. The image could be pulled everywhere by then, yet the scheduler kept away from node2 and node3, because each had failed this service at least five times in the last five minutes (from the source, swarmkit `manager/scheduler/scheduler.go`):

```go
const (
	// monitorFailures is the lookback period for counting failures of
	// a task to determine if a node is faulty for a particular service.
	monitorFailures = 5 * time.Minute

	// maxFailures is the number of failures within monitorFailures that
	// triggers downweighting of a node in the sorting function.
	maxFailures = 5
)
```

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
```

- **`monitorFailures = 5 * time.Minute`**, **`maxFailures = 5`**: a node with five failures or rejections of a service within five minutes is sorted last for that service.
- **`if recentFailuresA > recentFailuresB { return false }`**: when either node has reached five, the one with fewer failures wins, before the usual rule of spreading tasks evenly.

So a service that failed for a while can stay piled on one node after the cause is fixed, until the five minutes pass or something reschedules it ([[swarm-operations]] shows `docker service update --force` for rebalancing). The image is still `127.0.0.1:5000/site:1`, with no digest: the client could not pin it when the service was created.

Now two more versions: v2 serves `v2`, and v3 is broken on purpose, its command `false` exits at once with code 1:

```console runnable
$ cd /home/learner/lab/site && mkdir -p v2 v3 && printf "FROM nginx:alpine\nRUN echo v2 > /usr/share/nginx/html/index.html\n" > v2/Dockerfile && printf "FROM nginx:alpine\nCMD [\"false\"]\n" > v3/Dockerfile && cat v3/Dockerfile && docker build -q -t 127.0.0.1:5000/site:2 v2 && docker push -q 127.0.0.1:5000/site:2 && docker build -q -t 127.0.0.1:5000/site:3 v3 && docker push -q 127.0.0.1:5000/site:3 && wget -qO- http://127.0.0.1:5000/v2/site/tags/list
FROM nginx:alpine
CMD ["false"]
sha256:e35011ff97a0102cd9b909af2f3da57483077a2f9c11b0b8133dd9bf3c7fcd32
127.0.0.1:5000/site:2
sha256:93bf98fe85298d41c680637722a52a0669ab71b9ad21f3162d967ab4c1bef711
127.0.0.1:5000/site:3
{"name":"site","tags":["1","2","3"]}
```

- **`FROM nginx:alpine` / `CMD ["false"]`**: v3's Dockerfile, printed by `cat`.
- **`sha256:e35011ff…`** and **`sha256:93bf98fe…`**: the image IDs of v2 and v3, each followed by the name `docker push -q` prints.
- **`{"name":"site","tags":["1","2","3"]}`**: the registry's tag list, `GET /v2/site/tags/list`.

```quiz
id: why-registry
question: You build `app:1` on node1 and create a service with three replicas of it on a three-node swarm with no registry. What runs?
options:
  - text: One task on node1; node2 and node3 reject theirs because they cannot pull the image
    correct: true
  - text: Three tasks on node1, because the scheduler knows only node1 has the image
    why: "The scheduler does not look at node image stores for this; it spreads tasks, and the nodes without the image reject theirs."
  - text: Nothing, because the create fails without a registry
    why: "The CLI only warns that it could not record the digest, and the service is created."
  - text: Three tasks, because the managers send the image to the workers
    why: "Managers never ship images. Each node pulls from a registry."
explain: Each node pulls the image itself. Without a registry, only the node that already holds the image can run a task, and the others reject theirs with the pull error.
```

## Pinned to a digest

Create the service for the rest of this lesson, now that the registry is there:

```console runnable
$ docker service create --name site --replicas 3 --publish 8082:80 127.0.0.1:5000/site:1 | uniq; docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}' site; docker service inspect -f '{{range .Spec.TaskTemplate.Placement.Platforms}}{{.OS}}/{{.Architecture}} {{end}}' site
j9vax8m3q7yfenzhn2zdxp5t9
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
verify: Service j9vax8m3q7yfenzhn2zdxp5t9 converged
127.0.0.1:5000/site:1@sha256:c21714872f0004e32875ab6e4de347e1b44dab4125508ebe06834f702facd4ca
linux/arm64
```

- **`overall progress: 0 out of 3 tasks`** … **`verify: Service … converged`**: without `-d`, the CLI follows the tasks until they run, then waits 5 more seconds ("verify") to be sure they stay up.
- **`127.0.0.1:5000/site:1@sha256:c21714872f…`**: the image in the spec now carries the digest. The client asked the registry before sending the create, and replaced the tag with tag plus digest.
- **`linux/arm64`**: the platforms of the image, also from the registry. Nodes that are not `linux/arm64` would not get tasks. This image was built on an arm64 node and holds only that platform.

The docs describe this:

> When you create a service, the image's tag is resolved to the specific digest the tag points to **at the time of service creation**. Worker nodes for that service use that specific digest forever unless the service is explicitly updated.

A pinned digest means every node runs the same bytes, whatever happens to the tag later. The section *Reusing a tag* at the end of this lesson shows the opposite. With multi-platform images, the client also simplifies the platform list (from the source, docker `client/service_create.go`):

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
```

- **`p.OS == "unknown"`**: attestation manifests ([[supply-chain-security]]) are not platforms and are skipped.
- **`if strings.EqualFold(arch, "arm") { arch = "" }`**: for 32-bit ARM images only the OS is kept, because nodes report `armv7l` and would never match `arm`.

## The update policy

Every service carries two policies, one for updates and one for rollbacks:

```console runnable
$ docker service inspect -f '{{json .Spec.UpdateConfig}}' site; docker service inspect -f '{{json .Spec.RollbackConfig}}' site; docker service inspect --pretty site | sed -n '/^UpdateConfig/,/^ContainerSpec/p'
{"Parallelism":1,"FailureAction":"pause","Monitor":5000000000,"MaxFailureRatio":0,"Order":"stop-first"}
{"Parallelism":1,"FailureAction":"pause","Monitor":5000000000,"MaxFailureRatio":0,"Order":"stop-first"}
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
```

- **`Parallelism: 1`**: how many tasks are replaced at the same time. `0` means all of them at once.
- **`Delay`**: missing from the JSON because it is 0: no pause between one batch and the next.
- **`FailureAction: pause`**: what to do when a new task fails: `pause`, `continue` or `rollback`. (The rollback policy has only `pause` and `continue`.)
- **`Monitor: 5000000000`**: nanoseconds, 5 seconds. A new task that fails within this time after it started counts as a failed update.
- **`MaxFailureRatio: 0`**: the fraction of tasks allowed to fail before the failure action applies. `0` means the first failure counts.
- **`Order: stop-first`**: stop the old task before starting the new one, or `start-first` the other way round.

`--pretty` prints the same with names. These values were written into the service by the CLI at create time, from the swarm's defaults (from the source, swarmkit `api/defaults/service.go`):

```go
	Update: &api.UpdateConfig{
		FailureAction: api.UpdateConfig_PAUSE,
		Monitor:       gogotypes.DurationProto(5 * time.Second),
		Parallelism:   1,
		Order:         api.UpdateConfig_STOP_FIRST,
	},
	Rollback: &api.UpdateConfig{
		FailureAction: api.UpdateConfig_PAUSE,
		Monitor:       gogotypes.DurationProto(5 * time.Second),
		Parallelism:   1,
		Order:         api.UpdateConfig_STOP_FIRST,
	},
```

The docs give a different default:

> The default value for `--update-monitor` is 30 seconds, which means that a task failing in the first 30 seconds after it's started counts towards the service update failure threshold, and a failure after that is not counted.

The code and the service say **5 seconds**, the same as `--rollback-monitor` in the docs' own table. A task that crashes 10 seconds after it started does **not** stop an update unless you raise `--update-monitor`.

Each value has a flag on `docker service create` and `docker service update`: `--update-parallelism`, `--update-delay`, `--update-failure-action`, `--update-monitor`, `--update-max-failure-ratio`, `--update-order`, and the same six with `--rollback-` (`--rollback-failure-action` accepts only `pause` and `continue`).

## A rolling update, task by task

Update `site` to v2, one task at a time with 5 seconds between tasks. While it runs, ask node3 for the page every 0.2 seconds in the background, 110 times, through the routing mesh:

```console runnable
$ (for i in $(seq 1 110); do r=$(wget -qO- -T 1 http://node3:8082/ 2>/dev/null || echo ERR); echo "$r"; sleep 0.2; done > /home/learner/lab/poll.txt) & docker service update --update-delay 5s --image 127.0.0.1:5000/site:2 site | uniq; wait
site
overall progress: 0 out of 3 tasks
1/3:
2/3:
3/3:
overall progress: 0 out of 3 tasks
overall progress: 1 out of 3 tasks
overall progress: 2 out of 3 tasks
overall progress: 3 out of 3 tasks
verify: Waiting 5 seconds to verify that tasks are stable...
verify: Waiting 4 seconds to verify that tasks are stable...
verify: Waiting 3 seconds to verify that tasks are stable...
verify: Waiting 2 seconds to verify that tasks are stable...
verify: Waiting 1 seconds to verify that tasks are stable...
verify: Service site converged
```

- **`--update-delay 5s`**: changes the policy and starts the update in one command. Both apply to this update.
- **`overall progress: 1 out of 3 tasks`** … **`3 out of 3`**: one task replaced at a time.
- **`verify: Waiting 5 seconds to verify that tasks are stable...`**: once all three run v2, the CLI watches 5 more seconds, the monitor period.

What the 110 requests saw:

```console runnable
$ uniq -c /home/learner/lab/poll.txt | awk '{printf "%s×%s ", $1, $2} END {print ""}'; grep -c ERR /home/learner/lab/poll.txt
20×v1 1×v2 2×v1 1×v2 2×v1 1×v2 2×v1 1×v2 2×v1 1×v2 2×v1 1×v2 2×v1 1×v2 2×v1 1×v2 2×v1 1×v2 2×v1 1×v2 1×v1 1×v2 1×v1 1×v2 1×v1 1×v2 1×v1 1×v2 1×v1 1×v2 1×v1 1×v2 1×v1 2×v2 1×v1 2×v2 1×v1 2×v2 1×v1 2×v2 1×v1 2×v2 1×v1 2×v2 1×v1 2×v2 1×v1 2×v2 1×v1 2×v2 1×v1 2×v2 1×v1 19×v2
0
```

- **`20×v1`**: before the first task changed.
- **`1×v2 2×v1`**, repeated: one task in three serves v2. The mesh balances requests over the tasks in turn.
- **`1×v1 2×v2`**: two tasks in three serve v2.
- **`19×v2`**: all three.
- **`0`**: the number of `ERR` lines. Not one request failed while every task was replaced.

```diagram rolling-update
A service with three tasks of v1. The update replaces one task at a time with v2, waits, then moves on to the next, while the others keep serving.
```

The tasks, current and replaced:

```console runnable
$ docker service ps site --format '{{.Name}} {{.Image}} {{.Node}} {{.DesiredState}} {{.CurrentState}}'
site.1 127.0.0.1:5000/site:2 node2 Running Running 5 seconds ago
site.1 127.0.0.1:5000/site:1 node2 Shutdown Shutdown 5 seconds ago
site.2 127.0.0.1:5000/site:2 node1 Running Running 22 seconds ago
site.2 127.0.0.1:5000/site:1 node1 Shutdown Shutdown 23 seconds ago
site.3 127.0.0.1:5000/site:2 node3 Running Running 14 seconds ago
site.3 127.0.0.1:5000/site:1 node3 Shutdown Shutdown 14 seconds ago
```

- **`Running`** and **`Shutdown`** for each of `site.1`, `site.2`, `site.3`: each **slot** has its new task and the old one it replaced. The old tasks stay in the list as history, up to the swarm's task history limit ([[swarm-operations]]).
- **`127.0.0.1:5000/site:2`** with no digest, unlike the create. More on this below.

The tasks' own timestamps show the order:

```console runnable
$ docker inspect $(docker service ps -q site) | jq -r 'sort_by(.CreatedAt) | .[] | "slot \(.Slot) \(.Spec.ContainerSpec.Image | sub("@sha256:.*"; "")) created \(.CreatedAt[11:19]) \(.Status.State) since \(.Status.Timestamp[11:19])"'
slot 1 127.0.0.1:5000/site:1 created 19:23:52 shutdown since 19:24:19
slot 2 127.0.0.1:5000/site:1 created 19:23:52 shutdown since 19:24:01
slot 3 127.0.0.1:5000/site:1 created 19:23:52 shutdown since 19:24:10
slot 2 127.0.0.1:5000/site:2 created 19:23:58 running since 19:24:02
slot 3 127.0.0.1:5000/site:2 created 19:24:07 running since 19:24:11
slot 1 127.0.0.1:5000/site:2 created 19:24:16 running since 19:24:19
```

- **slot 2 first**: the new task was created at `19:23:58`, the old one stopped at `19:24:01`, the new one ran from `19:24:02`.
- **slot 3** 9 seconds later, then **slot 1**: each new task 9 seconds after the previous one. That is the time for the old task to stop and the new one to start (about 4 seconds), plus the 5 second delay.

The service itself:

```console runnable
$ docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}' site; docker service inspect -f '{{.PreviousSpec.TaskTemplate.ContainerSpec.Image}}' site; docker service inspect -f '{{.UpdateStatus.State}} | {{.UpdateStatus.Message}} | {{.UpdateStatus.StartedAt}} | {{.UpdateStatus.CompletedAt}}' site
127.0.0.1:5000/site:2
127.0.0.1:5000/site:1@sha256:c21714872f0004e32875ab6e4de347e1b44dab4125508ebe06834f702facd4ca
updating | update in progress | 2026-10-05 19:23:58.462754918 +0000 UTC | <nil>
```

- **`Spec … 127.0.0.1:5000/site:2`**: the new spec.
- **`PreviousSpec … site:1@sha256:c217…`**: the spec before this update, kept for rollbacks.
- **`updating | update in progress`**: the update is **not** finished, although the CLI already said `converged`.
- **`StartedAt`** and **`CompletedAt <nil>`**.

Two things in this output are worth explaining.

### The CLI's "converged" comes before the swarm's "completed"

The managers watch the new tasks for the monitor period after the last one starts. When the delay is as long as the monitor period or longer, they watch longer (from the source, swarmkit `manager/orchestrator/update/updater.go`):

```go
		// if a delay is set we need to monitor for a period longer than the delay
		// otherwise we will leave the monitorLoop before the task is done delaying
		if updateConfig.Delay >= monitoringPeriod {
			monitoringPeriod = updateConfig.Delay + 1*time.Second
		}
```

Here the delay (5 s) equals the monitor (5 s), so the managers watch for 6 s. The CLI has its own 5 second wait, counted from when it saw all tasks running, and returns before the managers finish. A second later, the state becomes `completed`. Scripts that need the end of an update should poll `{{.UpdateStatus.State}}`, as the practice checks in this lesson do.

### The new image was not pinned

`create` stored `site:1@sha256:…`; `update --image` stored `site:2`, a bare tag. The docs say the same pinning happens on updates (`docker service update` has `--no-resolve-image` to turn it off). The CLI builds the options for it and then sends something else (from the source, docker/cli `cli/command/service/update.go`):

```go
	updateOpts := client.ServiceUpdateOptions{}
	rollbackAction := "none"
	if rollback {
		rollbackAction = "previous"
	}

	spec := &res.Service.Spec
	err = updateService(ctx, apiClient, flags, spec)
	if err != nil {
		return err
	}

	if flags.Changed("image") {
		updateOpts.QueryRegistry = !options.noResolveImage
	}
```

```go
	response, err := apiClient.ServiceUpdate(ctx, res.Service.ID, client.ServiceUpdateOptions{
		Version: res.Service.Version,
		Spec:    *spec,

		EncodedRegistryAuth: encodedAuth,
		RegistryAuthFrom:    swarm.RegistryAuthSource(registryAuthFrom),
		Rollback:            rollbackAction,
	})
```

- **`updateOpts.QueryRegistry = !options.noResolveImage`**: the flag that asks the client to resolve the digest is set on `updateOpts`…
- **`apiClient.ServiceUpdate(ctx, res.Service.ID, client.ServiceUpdateOptions{…})`**: …but the call passes a new set of options without `QueryRegistry`, so the client never resolves it. The daemon resolves digests itself only for clients older than API 1.30 (from the source, moby `daemon/server/router/swarm/cluster_routes.go`):

```go
	queryRegistry := false
	if v := httputils.VersionFromContext(ctx); v != "" {
		if versions.LessThan(v, "1.30") {
			queryRegistry = true
		}
		adjustForAPIVersion(v, &service)
	}

	serviceSpec := service.ServiceSpec
	resp, err := sr.backend.UpdateService(vars["id"], version, serviceSpec, flags, queryRegistry)
```

So with Docker 29.8.1's CLI, `docker service update --image app:2` stores the tag, and every node pulls whatever `app:2` is when its task starts. `docker stack deploy` does resolve digests (next lesson). To pin by hand, pass the digest yourself, as the last section shows.

```quiz
id: converged-early
question: "The CLI printed `verify: Service site converged`, but `docker service inspect -f '{{.UpdateStatus.State}}' site` prints `updating`. Why?"
options:
  - text: The managers still watch the new tasks for their own monitoring period, which is longer when the delay is at least as long as the monitor
    correct: true
  - text: One task is still running the old image
    why: "All three run v2; the CLI only says converged when they do."
  - text: The update failed and is retrying
    why: "A failure would show as paused, or as a rollback."
  - text: The inspect output is cached
    why: "Inspect reads the managers' current state."
explain: The CLI's 5 second verify and the managers' monitoring period are separate. With a 5 s delay and a 5 s monitor, the managers watch for 6 s after the last task, so the state changes to `completed` a moment after the CLI returns.
```

## What starts a rollout

Not every `docker service update` replaces tasks. The function `chk` below records the running task IDs, applies one change, and compares the IDs after it:

```console runnable
$ chk() { b=$(docker service ps -q -f desired-state=running site | sort); docker service update -q "$@" site >/dev/null; a=$(docker service ps -q -f desired-state=running site | sort); if [ "$b" = "$a" ]; then echo "kept      $*"; else echo "replaced  $*"; fi; }; chk --update-parallelism 0; chk --update-delay 0s; chk --replicas 3; chk --label-add tier=web; chk --constraint-add node.platform.os==linux; chk --stop-grace-period 10s; chk --container-label-add tier=web; chk --env-add COLOR=blue; chk --publish-add 8083:8080; chk --publish-rm 8080; chk --force
kept      --update-parallelism 0
kept      --update-delay 0s
kept      --replicas 3
kept      --label-add tier=web
kept      --constraint-add node.platform.os==linux
replaced  --stop-grace-period 10s
replaced  --container-label-add tier=web
replaced  --env-add COLOR=blue
replaced  --publish-add 8083:8080
replaced  --publish-rm 8080
replaced  --force
```

- **kept**: the policy (`--update-parallelism`, `--update-delay`), `--replicas`, a service label (`--label-add`), and a placement constraint every current node already meets.
- **replaced**: everything that changes how the containers run: `--stop-grace-period`, container labels, environment, published ports, and `--force`.

The managers decide by comparing each task's copy of the spec with the service's (from the source, swarmkit `manager/orchestrator/task.go`):

```go
func IsTaskDirty(s *api.Service, t *api.Task, n *api.Node) bool {
	// If the spec version matches, we know the task is not dirty. However,
	// if it does not match, that doesn't mean the task is dirty, since
	// only a portion of the spec is included in the comparison.
	if t.SpecVersion != nil && s.SpecVersion != nil && *s.SpecVersion == *t.SpecVersion {
		return false
	}

	// Make a deep copy of the service and task spec for the comparison.
	serviceTaskSpec := *s.Spec.Task.Copy()

	// Task is not dirty if the placement constraints alone changed
	// and the node currently assigned can satisfy the changed constraints.
	if IsTaskDirtyPlacementConstraintsOnly(serviceTaskSpec, t) && nodeMatches(s, n) {
		return false
	}
```

```go
	return !reflect.DeepEqual(serviceTaskSpec, t.Spec) ||
		(t.Endpoint != nil && !reflect.DeepEqual(s.Spec.Endpoint, t.Endpoint.Spec))
```

- **`*s.SpecVersion == *t.SpecVersion`**: a task made from this exact spec version is clean.
- **`IsTaskDirtyPlacementConstraintsOnly(…) && nodeMatches(s, n)`**: only the constraints changed, and this task's node still meets them: clean.
- **`!reflect.DeepEqual(serviceTaskSpec, t.Spec)`**: the **task template** differs (image, command, environment, mounts, container labels, resources, restart policy, and so on): dirty.
- **`!reflect.DeepEqual(s.Spec.Endpoint, t.Endpoint.Spec)`**: the published ports or endpoint mode differ: dirty.

Replicas, service labels, the name and the update policy live outside the task template, so they never replace tasks. `--force` bumps a counter inside the template, `ForceUpdate`, which is why it always does.

```quiz
id: what-replaces
question: Which of these replaces running tasks?
options:
  - text: "`docker service update --env-add LOG=debug web`"
    correct: true
  - text: "`docker service update --replicas 5 web`"
    why: "Replicas are outside the task template; the managers only add or remove tasks."
  - text: "`docker service update --label-add team=a web`"
    why: "A service label is outside the task template. `--container-label-add` would replace them."
  - text: "`docker service update --update-parallelism 2 web`"
    why: "The policy itself is outside the task template."
explain: Tasks are replaced when the task template or the endpoint spec changes. Environment variables are part of the container spec, inside the template.
```

## Stop first or start first

`--update-order` decides, inside each slot, whether the old task stops before the new one starts. Force a rollout with the default, `stop-first`, and compare the times at which each slot's old task stopped and its new one started:

```console runnable
$ docker service update -q --update-parallelism 1 --update-order stop-first --force site >/dev/null; docker inspect $(docker service ps -q site) | jq -r 'group_by(.Slot)[] | sort_by(.CreatedAt) | .[-2:] | "slot \(.[0].Slot): old \(.[0].Status.State) at \(.[0].Status.Timestamp[11:23]), new \(.[1].Status.State) at \(.[1].Status.Timestamp[11:23])"'
slot 1: old shutdown at 19:25:53.678, new running at 19:25:54.042
slot 2: old shutdown at 19:25:49.957, new running at 19:25:50.288
slot 3: old shutdown at 19:25:57.431, new running at 19:25:57.806
```

- **`--update-parallelism 1`**: back to one at a time; the previous step had set it to 0.
- **`--force`**: replaces every task without changing anything else.
- **`group_by(.Slot)[] | sort_by(.CreatedAt) | .[-2:]`**: for each slot, the two most recent tasks, old then new.
- **`old shutdown at 19:25:49.957, new running at 19:25:50.288`**: in every slot, the old task stopped **before** the new one ran. For about a third of a second, that slot served nothing.

Now with `start-first`:

```console runnable
$ docker service update -q --update-order start-first --force site >/dev/null; docker inspect $(docker service ps -q site) | jq -r 'group_by(.Slot)[] | sort_by(.CreatedAt) | .[-2:] | "slot \(.[0].Slot): old \(.[0].Status.State) at \(.[0].Status.Timestamp[11:23]), new \(.[1].Status.State) at \(.[1].Status.Timestamp[11:23])"'
slot 1: old shutdown at 19:26:07.445, new running at 19:26:03.953
slot 2: old shutdown at 19:26:06.991, new running at 19:26:03.483
slot 3: old shutdown at 19:26:07.808, new running at 19:26:04.435
```

- **`new running at 19:26:03.483`**, **`old shutdown at 19:26:06.991`**: the new task ran first, and the old one stopped about 3.5 seconds later. For a while the slot had **two** tasks, so the service briefly runs one task more than its replicas.

Both orders come from one function of the updater (from the source, swarmkit `manager/orchestrator/update/updater.go`):

```go
		if order == api.UpdateConfig_START_FIRST {
			delayStartCh = u.restarts.DelayStart(ctx, nil, nil, updated.ID, 0, false)
			startThenStop = true
		} else {
			oldTask, err := u.removeOldTasks(ctx, batch, slot)
			if err != nil {
				return err
			}
			delayStartCh = u.restarts.DelayStart(ctx, nil, oldTask, updated.ID, 0, true)
		}
```

```go
			if updated.Status.State >= api.TaskStateRunning {
				u.updatedTasksMu.Lock()
				u.updatedTasks[updated.ID] = time.Now()
				u.updatedTasksMu.Unlock()

				if startThenStop && updated.Status.State == api.TaskStateRunning {
					err := u.store.Batch(func(batch *store.Batch) error {
						_, err := u.removeOldTasks(ctx, batch, slot)
						if err != nil {
							log.G(ctx).WithError(err).WithField("task.id", updated.ID).Warning("failed to remove old task after starting replacement")
						}
						return nil
					})
					return err
				}
				return nil
```

- **`START_FIRST`**: the new task is created and started at once (`DelayStart(…, nil, …, false)`, nothing to wait for). When it reports `RUNNING`, **`removeOldTasks`** stops the old one.
- **otherwise** (`STOP_FIRST`): `removeOldTasks` first, and the new task waits for the old one (`DelayStart(…, oldTask, …, true)`).

How long does a new task wait for the old one to stop? (from the source, swarmkit `manager/orchestrator/restart/restart.go`):

```go
		if waitForTask {
			select {
			case <-watch:
			case <-oldTaskTimer.C:
			case <-ctx.Done():
				return
			}
		}
```

- **`case <-watch`**: the old task stopped, or its node went down or was removed.
- **`case <-oldTaskTimer.C`**: or a timer ran out. The timer is `TaskTimeout`, one minute by default (`defaultOldTaskTimeout = time.Minute`). A task that takes longer to stop gets its replacement anyway.

Which to choose:

- **`stop-first`** never runs more tasks than the replicas, so it fits when resources are tight, a port is published in host mode (the routing mesh lesson showed that two tasks cannot hold one host port), or two copies must not run together (a task holding a lock or a file).
- **`start-first`** keeps every slot serving during the update, at the cost of one more task per batch for a few seconds.

## Healthchecks gate each step

The updater moves on when a new task is `RUNNING`. Without a healthcheck, `RUNNING` means the process started, not that it works. With a healthcheck, the node holds the task in `starting` until the first healthy result. Add one to the service, which also replaces its tasks, and look at them every 6 seconds:

```console runnable
$ docker service update -d --update-order stop-first --health-cmd 'wget -qO /dev/null http://127.0.0.1/ || exit 1' --health-interval 5s site >/dev/null; for s in 6 12 18; do sleep 6; echo "after $s s:"; docker service ps -f desired-state=running site --format '  {{.Name}} {{.CurrentState}}'; done
after 6 s:
site.1 Running 11 seconds ago
site.2 Running 12 seconds ago
site.3 Starting 2 seconds ago
after 12 s:
site.1 Running 17 seconds ago
site.2 Ready 3 seconds ago
site.3 Running 3 seconds ago
after 18 s:
site.2 Running less than a second ago
site.3 Running 9 seconds ago
```

- **`--health-cmd 'wget -qO /dev/null http://127.0.0.1/ || exit 1'`**: the check, run inside the container: fetch the page, exit 1 if it fails.
- **`--health-interval 5s`**: every 5 seconds. The first check runs 5 seconds after the container starts.
- **`site.3 Starting 2 seconds ago`**: the new task's container runs, but no check has passed yet. The update waits here.
- **`site.2 Ready 3 seconds ago`**: 6 seconds later, site.3 is healthy and `Running`, and site.2's replacement is `Ready`: created, its image there, waiting for the old site.2 to stop (`stop-first` again).
- **`after 18 s:`** only two lines: site.1's replacement is not meant to be running yet (its desired state is `Ready`), so `-f desired-state=running` hides it.

After 12 more seconds the update is still in progress, and node2 shows the health state:

```console runnable
$ sleep 12; docker service inspect -f '{{.UpdateStatus.State}}' site; ssh -n node2 "docker ps --filter label=com.docker.swarm.service.name=site --format '{{.Names}} {{.Status}}'"
updating
site.3.mo5mxga0j9p48vfohh9at6a0z Up 26 seconds (healthy)
```

- **`updating`**: each task now needs its first healthy check (about 5 s) before the next starts.
- **`Up 26 seconds (healthy)`**: `docker ps` on the node prints the health state after the uptime.

The node's executor waits for the health event before it reports the task as running and adds it to the service's load balancing (from the source, moby `daemon/cluster/executor/container/controller.go`):

```go
	// no health check
	if ctnr.Config == nil || ctnr.Config.Healthcheck == nil || len(ctnr.Config.Healthcheck.Test) == 0 || ctnr.Config.Healthcheck.Test[0] == "NONE" {
		if err := r.adapter.activateServiceBinding(); err != nil {
			log.G(ctx).WithError(err).Errorf("failed to activate service binding for container %s which has no healthcheck config", r.adapter.container.name())
			return err
		}
		return nil
	}
```

```go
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
```

- **`no health check`**: the task goes into the service's virtual IP (`activateServiceBinding`) as soon as the container starts.
- **`ActionHealthStatusUnhealthy`**: the container is stopped and the task fails with `dockerexec: unhealthy container`. During an update, that counts as a failed task.
- **`ActionHealthStatusHealthy`**: only now does the task join the virtual IP and report that it runs.

So a healthcheck does two jobs at once: no traffic reaches a task before it is healthy, and an update does not move on past a task that never becomes healthy.

## A failed update pauses

v3's command is `false`. Update to it, with the policy as it is now: `FailureAction: pause`, `MaxFailureRatio: 0`:

```console runnable
$ docker service update --image 127.0.0.1:5000/site:3 site | uniq
site
service update paused: update paused due to failure or early termination of task ownh167uwi5wrej0w9af52d32
overall progress: 0 out of 3 tasks
1/3:
2/3:
3/3:
overall progress: 0 out of 3 tasks
```

- **`service update paused: update paused due to failure or early termination of task ownh167…`**: the CLI's error, printed before the progress lines it had already queued. The first new task exited with code 1, and the managers paused the update.

What the service looks like:

```console runnable
$ docker service ps site --format '{{.Name}} {{.Image}} {{.DesiredState}} {{.CurrentState}} {{.Error}}' | head -8; docker service ls --filter name=site; docker service inspect --pretty site | sed -n '/^UpdateStatus/,/^ Message/p'
site.1 127.0.0.1:5000/site:2 Running Running 8 seconds ago
site.1 127.0.0.1:5000/site:2 Shutdown Shutdown 13 seconds ago
site.1 127.0.0.1:5000/site:2 Shutdown Shutdown 36 seconds ago
site.1 127.0.0.1:5000/site:2 Shutdown Shutdown 50 seconds ago
site.1 127.0.0.1:5000/site:2 Shutdown Shutdown about a minute ago
site.2 127.0.0.1:5000/site:3 Ready Assigned less than a second ago
site.2 127.0.0.1:5000/site:3 Shutdown Failed less than a second ago "task: non-zero exit (1)"
site.2 127.0.0.1:5000/site:2 Shutdown Shutdown less than a second ago
ID             NAME      MODE         REPLICAS   IMAGE                   PORTS
j9vax8m3q7yf   site      replicated   2/3        127.0.0.1:5000/site:3   *:8082->80/tcp
UpdateStatus:
 State:		paused
 Started:	3 seconds ago
 Message:	update paused due to failure or early termination of task ownh167uwi5wrej0w9af52d32
```

- **`site.2 … site:3 Shutdown Failed … "task: non-zero exit (1)"`**: the first replacement, which failed.
- **`site.2 … site:3 Ready Assigned less than a second ago`**: and a new one already. Pausing stops the **update**; the slot's restart policy still replaces its failed task, with the new spec, again and again.
- **`site.1 … site:2 Running`** and its four `Shutdown` lines: the earlier history of slot 1. Slots 1 and 3 were not touched by this update.
- **`REPLICAS 2/3`**, **`IMAGE … site:3`**: the service's spec says v3, two tasks still run v2.
- **`State: paused`**, **`Message: update paused due to failure…`**: the state is kept until someone acts.

The rule the managers applied (from the source, swarmkit `manager/orchestrator/update/updater.go`):

```go
		// If this failed/completed task is one that we
		// created as part of this update, we should
		// follow the failure action.
		u.updatedTasksMu.Lock()
		startedAt, found := u.updatedTasks[failedTask.ID]
		u.updatedTasksMu.Unlock()

		if found && (startedAt.IsZero() || time.Since(startedAt) <= monitoringPeriod) {
			failedTasks[failedTask.ID] = struct{}{}
			totalFailures++
			if float32(totalFailures)/float32(len(dirtySlots)) > updateConfig.MaxFailureRatio {
				switch updateConfig.FailureAction {
				case api.UpdateConfig_PAUSE:
					stopped = true
					message := fmt.Sprintf("update paused due to failure or early termination of task %s", failedTask.ID)
					u.pauseUpdate(ctx, service.ID, message)
					return true
				case api.UpdateConfig_ROLLBACK:
					// Never roll back a rollback
					if service.UpdateStatus != nil && service.UpdateStatus.State == api.UpdateStatus_ROLLBACK_STARTED {
						message := fmt.Sprintf("rollback paused due to failure or early termination of task %s", failedTask.ID)
						u.pauseUpdate(ctx, service.ID, message)
						return true
					}
					stopped = true
					message := fmt.Sprintf("update rolled back due to failure or early termination of task %s", failedTask.ID)
					u.rollbackUpdate(ctx, service.ID, message)
					return true
				}
			}
		}
```

- **`startedAt, found := u.updatedTasks[failedTask.ID]`**: only tasks **this update created** count. A task from before the update that crashes does not stop the update.
- **`startedAt.IsZero() || time.Since(startedAt) <= monitoringPeriod`**: a task that never reached `RUNNING`, or failed within the monitor period after it did.
- **`float32(totalFailures)/float32(len(dirtySlots)) > updateConfig.MaxFailureRatio`**: failures divided by the number of slots this update replaces. With a ratio of 0, one failure is enough.
- **`UpdateConfig_PAUSE`**: `update paused due to failure or early termination of task …`.
- **`UpdateConfig_ROLLBACK`**: `update rolled back due to…`, then `rollbackUpdate`, unless this update is **already** a rollback: "never roll back a rollback", it pauses instead.

## Rolling back by hand

`docker service rollback` puts the previous spec back:

```console runnable
$ docker service rollback site | uniq
site
rollback: manually requested rollback
overall progress: rolling back update: 0 out of 3 tasks
1/3:
2/3:
3/3:
overall progress: rolling back update: 2 out of 3 tasks
overall progress: rolling back update: 3 out of 3 tasks
verify: Waiting 5 seconds to verify that tasks are stable...
verify: Waiting 4 seconds to verify that tasks are stable...
verify: Waiting 3 seconds to verify that tasks are stable...
verify: Waiting 2 seconds to verify that tasks are stable...
verify: Waiting 1 seconds to verify that tasks are stable...
verify: Service site converged
```

- **`rollback: manually requested rollback`**: the managers' status message for a rollback you asked for.
- **`overall progress: rolling back update: 3 out of 3 tasks`**: the progress of the rollback, which uses the **rollback** policy (`RollbackConfig`), here still the defaults.

The spec and its previous version afterwards:

```console runnable
$ docker service inspect -f 'spec {{.Spec.TaskTemplate.ContainerSpec.Image}}' site; docker service inspect -f 'previous {{.PreviousSpec.TaskTemplate.ContainerSpec.Image}}' site; docker service inspect -f '{{.UpdateStatus.State}}: {{.UpdateStatus.Message}}' site
spec 127.0.0.1:5000/site:2
previous 127.0.0.1:5000/site:3
rollback_completed: rollback completed
```

- **`spec … site:2`**: v2 again.
- **`previous … site:3`**: the spec that was rolled back is now the previous one.
- **`rollback_completed: rollback completed`**.

The two specs swapped places (from the source, swarmkit `manager/controlapi/service.go`):

```go
		if request.Rollback == api.UpdateServiceRequest_PREVIOUS {
			if service.PreviousSpec == nil {
				return status.Errorf(codes.FailedPrecondition, "service %s does not have a previous spec", request.ServiceID)
			}

			curSpec := service.Spec.Copy()
			curSpecVersion := service.SpecVersion
			service.Spec = *service.PreviousSpec.Copy()
			service.SpecVersion = service.PreviousSpecVersion.Copy()
			service.PreviousSpec = curSpec
			service.PreviousSpecVersion = curSpecVersion

			service.UpdateStatus = &api.UpdateStatus{
				State:     api.UpdateStatus_ROLLBACK_STARTED,
				Message:   "manually requested rollback",
				StartedAt: ptypes.MustTimestampProto(time.Now()),
			}
		} else {
			service.PreviousSpec = service.Spec.Copy()
			service.PreviousSpecVersion = service.SpecVersion
			service.Spec = *request.Spec.Copy()
			// Set spec version. Note that this will not match the
			// service's Meta.Version after the store update. The
			// versions for the spec and the service itself are not
			// meant to be directly comparable.
			service.SpecVersion = service.Meta.Version.Copy()

			// Reset update status
			service.UpdateStatus = nil
		}
```

- **`request.Rollback == api.UpdateServiceRequest_PREVIOUS`**: a rollback. `Spec` and `PreviousSpec` swap, and the state becomes `ROLLBACK_STARTED` with the message `manually requested rollback`.
- **`else`**: any other update. The current spec becomes `PreviousSpec`, the request becomes `Spec`, and **`UpdateStatus = nil`** clears any paused state.

So a second rollback does not go further back. It swaps again, **forward** to v3:

```console runnable
$ docker service rollback -d site; sleep 12; docker service inspect -f 'spec {{.Spec.TaskTemplate.ContainerSpec.Image}}' site; docker service inspect -f '{{.UpdateStatus.State}}: {{.UpdateStatus.Message}}' site
site
spec 127.0.0.1:5000/site:3
rollback_paused: update paused due to failure or early termination of task h7jxgczc5jsostp8xvv8n6v81
```

- **`spec … site:3`**: the broken version again.
- **`rollback_paused: update paused due to failure or early termination of task h7jx…`**: v3 failed during the "rollback". Rollbacks never roll back, so this one paused, and the state is `rollback_paused`. The message still says `update paused`, because the pause branch of the code writes the same message in both cases.

`docker service update` with a known good image always leaves a paused state, because it clears `UpdateStatus`:

```console runnable
$ docker service update -q --image 127.0.0.1:5000/site:2 site; docker service inspect -f '{{.UpdateStatus.State}}' site; docker service update --rollback --update-delay 0s site
site
completed
other flags may not be combined with --rollback
```

- **`completed`**: after the update to v2.
- **`other flags may not be combined with --rollback`**: `docker service update --rollback` is the same as `docker service rollback`, and accepts no other change. The docs contradict themselves here:

> Other options can be combined with `--rollback`; for example, `--update-delay 0s`, to execute the rollback without a delay between tasks:

and a few lines later:

> Note that `--rollback` cannot be used in conjunction with other flags to `docker service update`.

The second is what the CLI does (from the source, docker/cli `cli/command/service/update.go`):

```go
	if rollback {
		// Rollback can't be combined with other flags.
		otherFlagsPassed := false
		flags.VisitAll(func(f *pflag.Flag) {
			if f.Name == flagRollback || f.Name == flagDetach || f.Name == flagQuiet {
				return
			}
			if flags.Changed(f.Name) {
				otherFlagsPassed = true
			}
		})
		if otherFlagsPassed {
			return errors.New("other flags may not be combined with --rollback")
		}
	}
```

Only `--detach` and `--quiet` may go with `--rollback`. To roll back with another pace, change the rollback policy first (`--rollback-parallelism`, `--rollback-delay`, … in its own update), then roll back.

## Resuming a paused update

A paused update stays paused until the service is updated again. Any update resumes it, even one that changes nothing. Pause one on purpose, then run `docker service update` with no flags:

```console runnable
$ docker service update -d --image 127.0.0.1:5000/site:3 site >/dev/null; sleep 10; docker service inspect -f '{{.UpdateStatus.State}}' site; docker service update -d site; sleep 1; docker service inspect -f 'spec {{.Spec.TaskTemplate.ContainerSpec.Image}}' site; docker service inspect -f 'previous {{.PreviousSpec.TaskTemplate.ContainerSpec.Image}}' site; sleep 10; docker service inspect -f '{{.UpdateStatus.State}}: {{.UpdateStatus.Message}}' site
paused
site
spec 127.0.0.1:5000/site:3
previous 127.0.0.1:5000/site:3
paused: update paused due to failure or early termination of task 3kb87r2xtc4ted20fj2hoxpsk
```

- **`paused`**: the update to v3 failed and paused.
- **`docker service update -d site`**: no changes at all.
- **`spec … site:3`**, **`previous … site:3`**: the empty update was still an update. `PreviousSpec` became the current spec, so **v2 is gone** from the service. A `docker service rollback` now goes from v3 to v3.
- **`paused: … task 3kb87r…`**: and the resumed update failed again on the same broken image.

When an update pauses, decide first: roll back (`docker service rollback`, while the previous spec is still the good one), or fix forward with a good image. "Retry by updating" throws the way back away.

```quiz
id: rollback-twice
question: A service ran v1, was updated to v2, and you ran `docker service rollback` twice. What runs now?
options:
  - text: v2, because each rollback swaps the spec and the previous spec
    correct: true
  - text: v1, because the second rollback has nothing older to go to
    why: "There is only one previous spec, and the first rollback made it v2."
  - text: The image from before v1
    why: "The service keeps one previous spec, not a history."
  - text: Nothing; the second rollback fails with no previous spec
    why: "That happens after an automatic rollback, which clears the previous spec. A manual one keeps it."
explain: A manual rollback swaps `Spec` and `PreviousSpec`, so rolling back twice returns to where you started.
```

## Rolling back automatically

Set the failure action to `rollback`, with a 10 second monitor. Go back to v2 first:

```console runnable
$ docker service update -q --image 127.0.0.1:5000/site:2 site; docker service update --update-failure-action rollback --update-monitor 10s site | uniq
site
site
overall progress: 0 out of 3 tasks
1/3:
2/3:
3/3:
overall progress: 2 out of 3 tasks
overall progress: 3 out of 3 tasks
verify: Waiting 11 seconds to verify that tasks are stable...
verify: Waiting 10 seconds to verify that tasks are stable...
verify: Waiting 9 seconds to verify that tasks are stable...
verify: Waiting 8 seconds to verify that tasks are stable...
verify: Waiting 7 seconds to verify that tasks are stable...
verify: Waiting 6 seconds to verify that tasks are stable...
verify: Waiting 5 seconds to verify that tasks are stable...
verify: Waiting 4 seconds to verify that tasks are stable...
verify: Waiting 3 seconds to verify that tasks are stable...
verify: Waiting 2 seconds to verify that tasks are stable...
verify: Waiting 1 seconds to verify that tasks are stable...
verify: Service site converged
```

- **`site`** twice: the two updates, the first one quiet.
- The second update changes only the policy, so no task is replaced: the progress goes straight to `3 out of 3`.
- **`verify: Waiting 11 seconds`**: the CLI waits for the monitor period, now 10 s. It counts from 11 because it prints the whole seconds left plus one.

Update to the broken v3:

```console runnable
$ docker service update --image 127.0.0.1:5000/site:3 site | uniq
site
overall progress: 0 out of 3 tasks
1/3:
2/3:
3/3:
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
2/3: task: non-zero exit (1)
overall progress: 0 out of 3 tasks
overall progress: rolling back update: 2 out of 3 tasks
overall progress: rolling back update: 3 out of 3 tasks
verify: Waiting 10 seconds to verify that tasks are stable...
verify: Waiting 9 seconds to verify that tasks are stable...
verify: Waiting 8 seconds to verify that tasks are stable...
verify: Waiting 7 seconds to verify that tasks are stable...
verify: Waiting 6 seconds to verify that tasks are stable...
verify: Waiting 5 seconds to verify that tasks are stable...
verify: Waiting 4 seconds to verify that tasks are stable...
verify: Waiting 3 seconds to verify that tasks are stable...
verify: Waiting 2 seconds to verify that tasks are stable...
verify: Waiting 1 seconds to verify that tasks are stable...
verify: Service site converged
rollback: rollback completed
```

- **`2/3: task: non-zero exit (1)`**, again and again: the CLI's progress for slot 2. In a terminal these lines are redrawn in place; piped, each redraw is a new line.
- **`overall progress: rolling back update: 2 out of 3 tasks`**: the managers saw the failure and rolled back on their own.
- **`verify: Waiting 10 seconds`** … **`rollback: rollback completed`**.

Afterwards:

```console runnable
$ docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}} {{.Spec.UpdateConfig.FailureAction}}' site; docker service inspect -f '{{.UpdateStatus.State}}: {{.UpdateStatus.Message}}' site; docker service inspect -f '{{.PreviousSpec}}' site; docker service rollback site
127.0.0.1:5000/site:2 rollback
rollback_completed: rollback completed
<nil>
Error response from daemon: rpc error: code = FailedPrecondition desc = service j9vax8m3q7yfenzhn2zdxp5t9 does not have a previous spec
```

- **`site:2 rollback`**: v2, with the failure action still `rollback`.
- **`<nil>`**: **no previous spec**.
- **`does not have a previous spec`**: so a manual rollback is refused (`FailedPrecondition`).

An automatic rollback, unlike a manual one, drops the spec it rolled back from (from the source, swarmkit `manager/orchestrator/update/updater.go`):

```go
		service.UpdateStatus.State = api.UpdateStatus_ROLLBACK_STARTED
		service.UpdateStatus.Message = message

		if service.PreviousSpec == nil {
			return errors.New("cannot roll back service because no previous spec is available")
		}
		service.Spec = *service.PreviousSpec
		service.SpecVersion = service.PreviousSpecVersion.Copy()
		service.PreviousSpec = nil
		service.PreviousSpecVersion = nil
```

- **`service.Spec = *service.PreviousSpec`**: the previous spec comes back…
- **`service.PreviousSpec = nil`**: …and nothing is kept to go back to.

Which failure action applies when you change the action and the image in the **same** command? Set it back to `pause`, then update with `--update-failure-action rollback --image …site:3` together:

```console runnable
$ docker service update -q --update-failure-action pause site; docker service update -d --update-failure-action rollback --image 127.0.0.1:5000/site:3 site >/dev/null; sleep 20; docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}} {{.Spec.UpdateConfig.FailureAction}}' site; docker service inspect -f '{{.UpdateStatus.State}}' site
site
127.0.0.1:5000/site:2 pause
rollback_completed
```

- **`site:2 pause`**: the update was rolled back, so the `rollback` given in the same command applied: the managers read the policy from the new spec.
- **`pause`**: and the rollback restored the whole previous spec, including its policy. The `rollback` you set went away with the image it came with.
- **`rollback_completed`**.

So a failure action is part of the spec like everything else: set it in its own update if you want it to stay.

## Tolerating failures

`--update-max-failure-ratio` lets some tasks fail before the failure action applies. With 0.5 and three slots:

```console runnable
$ docker service update -d --update-max-failure-ratio 0.5 --image 127.0.0.1:5000/site:3 site >/dev/null; sleep 15; docker service inspect -f '{{.UpdateStatus.State}}: {{.UpdateStatus.Message}}' site; docker service ps -f desired-state=running site --format '{{.Name}} {{.Image}} {{.CurrentState}}'
paused: update paused due to failure or early termination of task peoclh45rqucens5zkeoslf8m
site.1 127.0.0.1:5000/site:2 Running about a minute ago
```

- **`paused: … task peoclh45…`**: the first failure was 1 of 3, 0.33, not more than 0.5, so the update went on. The second was 2 of 3, 0.67, and the update paused.
- **`site.1 … site:2 Running`**: the only task meant to be running is the one slot that was never replaced. The other two slots hold v3 tasks, failing and restarting.

And `--update-failure-action continue`:

```console runnable
$ docker service update -q --update-max-failure-ratio 0 --image 127.0.0.1:5000/site:2 site; docker service update -d --update-failure-action continue --image 127.0.0.1:5000/site:3 site >/dev/null; sleep 25; docker service inspect -f '{{.UpdateStatus.State}}: {{.UpdateStatus.Message}}' site; docker service ls --filter name=site
site
completed: update completed
ID             NAME      MODE         REPLICAS   IMAGE                   PORTS
j9vax8m3q7yf   site      replicated   0/3        127.0.0.1:5000/site:3   *:8082->80/tcp
```

- **`site`**: the first, quiet update back to v2 (and ratio 0).
- **`completed: update completed`**.
- **`REPLICAS 0/3`** with **`site:3`**: the update "completed" with **no task running**.

With `continue`, the updater does not even watch for failures (from the source, swarmkit `manager/orchestrator/update/updater.go`):

```go
	var failedTaskWatch chan events.Event

	if updateConfig.FailureAction != api.UpdateConfig_CONTINUE {
		var cancelWatch func()
		failedTaskWatch, cancelWatch = state.Watch(
			u.store.WatchQueue(),
			api.EventUpdateTask{
				Task:   &api.Task{ServiceID: service.ID, Status: api.TaskStatus{State: api.TaskStateRunning}},
				Checks: []api.TaskCheckFunc{api.TaskCheckServiceID, state.TaskCheckStateGreaterThan},
			},
		)
		defer cancelWatch()
	}
```

- **`if updateConfig.FailureAction != api.UpdateConfig_CONTINUE`**: only `pause` and `rollback` open the watch on failed tasks. With `continue`, every slot is replaced and the update is complete when the last one has been, whatever the tasks did.

`continue` suits batch-like services where a failed task means little. For a web service it rolls a broken release out everywhere.

## The rollback policy

Roll back to v2 by hand (the update in the last step kept v2 as the previous spec), then give the rollback its own policy: all tasks at once, no delay, a 2 second monitor, start-first:

```console runnable
$ docker service rollback -q site; docker service ls --filter name=site; docker service update -q --rollback-parallelism 0 --rollback-delay 0s --rollback-monitor 2s --rollback-order start-first site; docker service inspect -f '{{json .Spec.RollbackConfig}}' site
site
ID             NAME      MODE         REPLICAS   IMAGE                   PORTS
j9vax8m3q7yf   site      replicated   3/3        127.0.0.1:5000/site:2   *:8082->80/tcp
site
{"Parallelism":0,"FailureAction":"pause","Monitor":2000000000,"MaxFailureRatio":0,"Order":"start-first"}
```

- **`3/3 … site:2`**: the rollback worked.
- **`{"Parallelism":0,…,"Monitor":2000000000,…,"Order":"start-first"}`**: the rollback policy. `Delay` is missing from the JSON because it is 0.

That JSON shows the sixth of the six at its default: `MaxFailureRatio` is `0`, and
`--rollback-max-failure-ratio` is the flag that moves it - the rollback twin of the
`--update-max-failure-ratio` in *Tolerating failures* above. On a separate service left with the
default rollback policy, so that the two sides can be told apart:

```console runnable
$ docker service update --rollback-max-failure-ratio 0.25 --rollback-parallelism 2 lim >/dev/null
$ docker service inspect lim -f '{{json .Spec.RollbackConfig}}'
{"Parallelism":2,"FailureAction":"pause","Monitor":5000000000,"MaxFailureRatio":0.25,"Order":"stop-first"}
$ docker service inspect lim -f '{{json .Spec.UpdateConfig}}'
{"Parallelism":1,"FailureAction":"pause","Monitor":5000000000,"MaxFailureRatio":0,"Order":"stop-first"}
```

Two policies that do not touch each other: the rollback's ratio is now 0.25 and the update's is
still 0. A ratio is meant to sit between 0 and 1, and nothing checks that it does:

```console runnable
$ docker service update --rollback-max-failure-ratio 2 lim >/dev/null; echo "exit=$?"
exit=0
$ docker service inspect lim -f '{{json .Spec.RollbackConfig}}' | grep -o '"MaxFailureRatio":[^,}]*'
"MaxFailureRatio":2
$ docker service update --rollback-max-failure-ratio -1 lim >/dev/null; echo "exit=$?"
exit=0
$ docker service inspect lim -f '{{json .Spec.RollbackConfig}}' | grep -o '"MaxFailureRatio":[^,}]*'
"MaxFailureRatio":-1
```

Both are taken and stored as handed over. The spec is a record of what was asked for, not a
promise that it means anything - the same lesson `--limit-pids` teaches with a negative value in
[[swarm-operations]].

Which policy does a rollback use? (from the source, swarmkit `manager/orchestrator/update/updater.go`):

```go
	if service.UpdateStatus != nil && service.UpdateStatus.State == api.UpdateStatus_ROLLBACK_STARTED {
		monitoringPeriod, _ = gogotypes.DurationFromProto(defaults.Service.Rollback.Monitor)
		updateConfig = service.Spec.Rollback
		if updateConfig == nil {
			updateConfig = defaults.Service.Rollback
		}
	} else {
		monitoringPeriod, _ = gogotypes.DurationFromProto(defaults.Service.Update.Monitor)
		updateConfig = service.Spec.Update
		if updateConfig == nil {
			updateConfig = defaults.Service.Update
		}
	}
```

- **`ROLLBACK_STARTED`**: during a rollback, `service.Spec.Rollback`; otherwise `service.Spec.Update`.
- **`service.Spec`**: by the time a rollback runs, the specs have already been swapped, so `service.Spec` is the spec being **restored**. Its rollback policy is the one used. Set the rollback policy in an update **before** the risky one, as here, so that the spec kept as previous carries it.

## Jobs have no update policy

Jobs (the services lesson) run to completion and are re-run, not rolled:

```console runnable
$ docker service create -d -q --name once --mode replicated-job busybox true; docker service update -q --update-delay 5s once; docker service update -q --rollback-delay 5s once; docker service inspect -f '{{json .Spec.UpdateConfig}} {{json .Spec.RollbackConfig}}' once; docker service rm once
3nkfrbhmsbs98hmcv5q714kux
Error response from daemon: rpc error: code = InvalidArgument desc = Jobs may not have an update config
once
{"Parallelism":1,"FailureAction":"pause","Monitor":5000000000,"MaxFailureRatio":0,"Order":"stop-first"} {"Parallelism":1,"Delay":5000000000,"FailureAction":"pause","Monitor":5000000000,"MaxFailureRatio":0,"Order":"stop-first"}
once
```

- **`Jobs may not have an update config`**: `--update-delay` on a job is refused by the managers (`InvalidArgument`).
- **`once`** after `--rollback-delay 5s`: a rollback policy is **accepted**.
- **`{"Parallelism":1,…}`**: an update policy shows anyway. `docker service inspect` asks the daemon to fill in default values for empty fields (from the source, docker/cli `cli/command/service/inspect.go`), so the defaults appear although the job has none stored:

```go
		// Service inspect shows defaults values in empty fields.
		res, err := apiClient.ServiceInspect(ctx, ref, client.ServiceInspectOptions{InsertDefaults: true})
```

- **`{"Parallelism":1,"Delay":5000000000,…}`**: the stored rollback policy, with the delay.

The managers check only the update policy (from the source, swarmkit `manager/controlapi/service.go`):

```go
func validateJob(spec *api.ServiceSpec) error {
	if spec.Update != nil {
		return status.Errorf(codes.InvalidArgument, "Jobs may not have an update config")
	}
	return nil
}
```

`docker service create` is stricter: it refuses both for a job before sending anything (from the source, docker/cli `cli/command/service/opts.go`):

```go
	// update and rollback configuration is not supported for jobs. If these
	// flags are not set, then the values will be nil. If they are non-nil,
	// then return an error.
	if (serviceMode.ReplicatedJob != nil || serviceMode.GlobalJob != nil) && (updateConfig != nil || rollbackConfig != nil) {
		return service, errors.New("update and rollback configuration is not supported for jobs")
	}
```

## Reusing a tag

The service runs `127.0.0.1:5000/site:2`, by tag, since the CLI did not pin it. Rebuild v2 with different content, `v2-rebuilt`, and push it **under the same tag**:

```console runnable
$ cd /home/learner/lab/site && mkdir -p v2b && printf "FROM nginx:alpine\nRUN echo v2-rebuilt > /usr/share/nginx/html/index.html\n" > v2b/Dockerfile && docker build -q -t 127.0.0.1:5000/site:2 v2b && docker push -q 127.0.0.1:5000/site:2
sha256:8e87ce4b8ffe89874103762e7b10c3241e0998a7057c6f7e0517161117a07dff
127.0.0.1:5000/site:2
```

- **`sha256:8e87ce4b…`**: a new image ID; the tag `2` in the registry now points to it.

Nothing happens to the service: its spec did not change. Now kill the task on node2, as a crash would:

```console runnable
$ docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}' site; ssh -n node2 'docker kill $(docker ps -q --filter label=com.docker.swarm.service.name=site)'; sleep 18; for n in node1 node2 node3; do echo "$n: $(ssh -n $n "docker exec \$(docker ps -q --filter label=com.docker.swarm.service.name=site) cat /usr/share/nginx/html/index.html")"; done; docker service ps -f desired-state=running site --format '{{.Name}} {{.Image}} {{.Node}}'
127.0.0.1:5000/site:2
eb58fe3b7870
node1: v2
node2: v2-rebuilt
node3: v2
site.1 127.0.0.1:5000/site:2 node2
site.2 127.0.0.1:5000/site:2 node1
site.3 127.0.0.1:5000/site:2 node3
```

- **`127.0.0.1:5000/site:2`**: the spec, a tag.
- **`eb58fe3b7870`**: the container `docker kill` stopped.
- **`node2: v2-rebuilt`**: the replacement task on node2 pulled the tag again and got the new image.
- **`node1: v2`**, **`node3: v2`**: the others still run the old one.

One service, one spec, two different programs. Nodes pull a tag every time a task starts; only a digest they already hold is skipped (from the source, moby `daemon/cluster/executor/container/adapter.go`):

```go
func (c *containerAdapter) pullImage(ctx context.Context) error {
	spec := c.container.spec()

	// Skip pulling if the image is referenced by image ID.
	if _, err := digest.Parse(spec.Image); err == nil {
		return nil
	}

	// Skip pulling if the image is referenced by digest and already
	// exists locally.
	named, err := reference.ParseNormalizedNamed(spec.Image)
	if err == nil {
		if _, ok := named.(reference.Canonical); ok {
			_, err := c.imageBackend.GetImage(ctx, spec.Image, imagebackend.GetImageOpts{})
			if errors.Is(err, context.Canceled) || errors.Is(err, context.DeadlineExceeded) {
				return err
			}
			if err == nil {
				return nil
			}
		}
	}
```

- **`digest.Parse(spec.Image)`**: an image ID is never pulled.
- **`named.(reference.Canonical)`** and **`GetImage`** succeeds: a name with a digest that is already on the node is not pulled again.
- Anything else, a tag, is pulled. Node restarts, drains, crashes and scaling all start tasks, so all of them can bring in a different image under the same tag.

The fix is a digest. `RepoDigests` holds the one the push recorded; update the service to it:

```console runnable
$ docker image inspect -f '{{json .RepoDigests}}' 127.0.0.1:5000/site:2; docker service update -q --image "$(docker image inspect -f '{{index .RepoDigests 0}}' 127.0.0.1:5000/site:2)" site; docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}' site; for n in node1 node2 node3; do echo "$n: $(ssh -n $n "docker exec \$(docker ps -q --filter label=com.docker.swarm.service.name=site) cat /usr/share/nginx/html/index.html")"; done
["127.0.0.1:5000/site@sha256:8e87ce4b8ffe89874103762e7b10c3241e0998a7057c6f7e0517161117a07dff"]
site
127.0.0.1:5000/site@sha256:8e87ce4b8ffe89874103762e7b10c3241e0998a7057c6f7e0517161117a07dff
node1: v2-rebuilt
node2: v2-rebuilt
node3: v2-rebuilt
```

- **`["127.0.0.1:5000/site@sha256:8e87ce4b…"]`**: the image's name with its digest in that registry.
- **`127.0.0.1:5000/site@sha256:8e87ce4b…`**: the spec now names exactly one image.
- **`v2-rebuilt`** on all three nodes: the image changed, so every task was replaced, and all pulled the same bytes. From now on a push to `site:2` changes nothing in this service.

```quiz
id: tag-mixed
question: A service runs `app:2` without a digest. Someone pushes a new image as `app:2`, and later one node restarts. What happens?
options:
  - text: The tasks started on that node pull the new `app:2`, and the other nodes keep the old one
    correct: true
  - text: Nothing changes; tasks always use the image they started with
    why: "New tasks pull the tag again when they start."
  - text: The managers roll the whole service to the new image
    why: "The spec did not change, so there is no update."
  - text: The restarted node's tasks fail because the digest no longer matches
    why: "There is no digest in the spec to compare with."
explain: A tag is pulled every time a task starts. Only a digest in the spec keeps every node on the same image.
```

```mistakes
- **Deploying an image built on one node.** The other nodes reject their tasks, and the scheduler may keep piling tasks onto the one node that has it for five minutes after a registry appears. Push to a registry first.
- **Reusing a tag for a new release.** Nodes pull a tag every time a task starts, so a crash or a drain brings the new image to one node while the rest keep the old one. With Docker 29.8.1's CLI, `docker service update --image` does not pin the digest; pass `name@sha256:…` yourself, or use `docker stack deploy`.
- **Trusting the documented 30 second monitor.** The default is 5 seconds. A task that crashes 10 seconds after it started does not stop the update unless you raise `--update-monitor`.
- **Updates with no healthcheck.** A task that starts and then serves errors counts as a success, and the update moves on.
- **`--update-failure-action continue` on a web service.** It completes the update even when no new task stays up.
- **Resuming a paused update with `docker service update`.** Any update, even an empty one, makes the broken spec the previous spec. Roll back first, or update to a known good image.
- **Expecting a second `docker service rollback` to go further back.** It swaps back to the spec you just left.
- **Rolling back after an automatic rollback.** The automatic one cleared the previous spec, so the manual one is refused.
- **Setting the failure action in the same command as a risky image.** If the update rolls back, the policy goes back with it.
- **Treating the CLI's `converged` as the end of the update.** Scripts should wait for `{{.UpdateStatus.State}}` to be `completed`.
```

## Practice

```task
id: registry
title: A registry for the swarm
goal: |
  Run a service **registry** from `registry:3`, publishing port **5000**. Build the two versions of the site from this lesson and push them as `127.0.0.1:5000/site:1` and `127.0.0.1:5000/site:2`.
hints: ["The commands are in the first section; run them in order."]
setup: |
  @include shared/cluster.sh
checks:
  - name: registry publishes port 5000
    run: docker service inspect -f '{{range .Endpoint.Ports}}{{.PublishedPort}}:{{.TargetPort}}{{end}}' registry
    expect: "5000:5000"
  - name: The registry holds site:1 and site:2
    run: wget -qO- -T 3 http://127.0.0.1:5000/v2/site/tags/list | jq -r '.tags | sort | join(" ")'
    expect: 1 2
  - name: node3 can pull site:2 through the mesh
    run: ssh -n node3 docker pull -q 127.0.0.1:5000/site:2
    expect: 127.0.0.1:5000/site:2
solution: |
  docker service create --name registry --publish 5000:5000 registry:3
  mkdir -p /home/learner/lab/swarm/site/v1 /home/learner/lab/swarm/site/v2 && cd /home/learner/lab/swarm/site
  printf 'FROM nginx:alpine\nRUN echo v1 > /usr/share/nginx/html/index.html\n' > v1/Dockerfile
  printf 'FROM nginx:alpine\nRUN echo v2 > /usr/share/nginx/html/index.html\n' > v2/Dockerfile
  docker build -t 127.0.0.1:5000/site:1 v1 && docker push 127.0.0.1:5000/site:1
  docker build -t 127.0.0.1:5000/site:2 v2 && docker push 127.0.0.1:5000/site:2
  cd /home/learner/lab
```

```task
id: rolling
title: Roll out version 2
goal: |
  Create a service **site** with **3 replicas** of `127.0.0.1:5000/site:1`, publishing port **8082** to 80. Give it an update policy of **one task at a time**, **5 seconds** apart, **start-first**, rolling back on failure. Then update it to `127.0.0.1:5000/site:2`.
hints:
  - "The options are `--update-parallelism`, `--update-delay`, `--update-order` and `--update-failure-action`."
  - "`docker service update --image …` does the rollout."
setup: |
  @include shared/cluster.sh
  @include shared/site.sh
checks:
  - name: The update policy is 1 at a time, 5s apart, start-first, rollback on failure
    run: docker service inspect -f '{{.Spec.UpdateConfig.Parallelism}} {{.Spec.UpdateConfig.Delay}} {{.Spec.UpdateConfig.Order}} {{.Spec.UpdateConfig.FailureAction}}' site
    expect: 1 5s start-first rollback
  - name: site runs version 2
    run: docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}' site
    match: '127\.0\.0\.1:5000/site:2(@sha256:[0-9a-f]{64})?'
  - name: The update completed
    run: docker service inspect -f '{{.UpdateStatus.State}}' site
    expect: completed
    within: 30
  - name: Every node serves v2
    run: for n in node1 node2 node3; do wget -qO- -T 3 http://$n:8082; done | tr '\n' ' '
    expect: v2 v2 v2
solution: |
  docker service create --name site --replicas 3 --publish 8082:80 --update-parallelism 1 --update-delay 5s --update-order start-first --update-failure-action rollback 127.0.0.1:5000/site:1
  docker service update --image 127.0.0.1:5000/site:2 site
```

```task
id: auto-rollback
title: A release that rolls itself back
goal: |
  Build a broken version 3 from `nginx:alpine` whose command is `false`, so its containers exit at once, and push it as `127.0.0.1:5000/site:3`. Update **site** to it and watch the swarm roll back to version 2 on its own.
hints:
  - "`CMD [\"false\"]` in a Dockerfile makes the container exit with code 1."
  - "The failure action you set in the last task does the rolling back."
setup: |
  @include shared/cluster.sh
  @include shared/site.sh
  docker service inspect site >/dev/null 2>&1 || docker service create -q --name site --replicas 3 --publish 8082:80 --update-parallelism 1 --update-delay 5s --update-order start-first --update-failure-action rollback 127.0.0.1:5000/site:2 >/dev/null
checks:
  - name: site:3 is in the registry
    run: wget -qO- -T 3 http://127.0.0.1:5000/v2/site/tags/list | jq -r '.tags | index("3") != null'
    expect: "true"
  - name: The update to site:3 was rolled back
    run: docker service inspect -f '{{.UpdateStatus.State}}' site
    expect: rollback_completed
    within: 40
  - name: site runs version 2 again
    run: docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}' site
    match: '127\.0\.0\.1:5000/site:2(@sha256:[0-9a-f]{64})?'
  - name: It still serves v2
    run: wget -qO- -T 3 http://node2:8082
    expect: v2
solution: |
  mkdir -p /home/learner/lab/swarm/site/v3 && cd /home/learner/lab/swarm/site
  printf 'FROM nginx:alpine\nCMD ["false"]\n' > v3/Dockerfile
  docker build -t 127.0.0.1:5000/site:3 v3 && docker push 127.0.0.1:5000/site:3
  docker service update --image 127.0.0.1:5000/site:3 site
  cd /home/learner/lab
```

```task
id: pin-release
title: Pin the release
goal: |
  **site** runs `127.0.0.1:5000/site:2` by tag, so any node that starts a task pulls whatever the tag means at that moment. Update **site** to the **digest** of `127.0.0.1:5000/site:2`, so every task runs exactly that image even if someone pushes the tag again.
hints:
  - "After `docker pull`, `docker image inspect -f '{{index .RepoDigests 0}}' 127.0.0.1:5000/site:2` prints the name with its digest."
  - "`docker service update --image <name>@sha256:<digest> site` sets it."
setup: |
  @include shared/cluster.sh
  @include shared/site.sh
  docker service rm site >/dev/null 2>&1; i=0; while docker service inspect site >/dev/null 2>&1 && [ $i -lt 20 ]; do i=$((i + 1)); sleep 1; done
  docker service create -q --name site --replicas 3 --publish 8082:80 127.0.0.1:5000/site:1 >/dev/null
  docker service update -q --image 127.0.0.1:5000/site:2 site >/dev/null
checks:
  - name: site's image is pinned by digest
    run: docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}' site
    match: '127\.0\.0\.1:5000/site(:2)?@sha256:[0-9a-f]{64}'
  - name: The digest is the one site:2 has in the registry
    run: docker pull -q 127.0.0.1:5000/site:2 >/dev/null; [ "$(docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}' site | sed 's/.*@//')" = "$(docker image inspect -f '{{index .RepoDigests 0}}' 127.0.0.1:5000/site:2 | sed 's/.*@//')" ] && echo same
    expect: same
  - name: The update completed
    run: docker service inspect -f '{{.UpdateStatus.State}}' site
    expect: completed
    within: 40
  - name: Every node serves v2
    run: for n in node1 node2 node3; do wget -qO- -T 3 http://$n:8082; done | tr '\n' ' '
    expect: v2 v2 v2
solution: |
  docker pull -q 127.0.0.1:5000/site:2
  docker service update --image "$(docker image inspect -f '{{index .RepoDigests 0}}' 127.0.0.1:5000/site:2)" site
```
