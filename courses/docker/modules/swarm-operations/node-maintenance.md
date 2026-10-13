---
id: node-maintenance
title: Node maintenance
summary: Machines need patches, reboots and, one day, replacing. Read the node list and a node's record; pause and drain nodes and see what happens to replicated, global and standalone containers; drain a manager; bring nodes back and rebalance; stop an engine without draining and time the swarm's reaction; promote and demote managers, and meet the checks that refuse a demotion; leave and remove workers and managers, forcibly too; and keep services from depending on plugins the nodes lack.
minutes: 30
objectives:
  - Read `docker node ls`, `docker node inspect` and `docker node ps`
  - Pause and drain nodes, and predict what happens to each kind of task and container
  - Bring nodes back into service and rebalance a service
  - Explain what the managers do when a node stops without being drained
  - Promote and demote managers, and read why a demotion is refused
  - Retire workers and managers cleanly, and remove an unreachable node by force
sources:
  - title: "Manage nodes in a swarm"
    url: https://docs.docker.com/engine/swarm/manage-nodes/
  - title: "Drain a node on the swarm"
    url: https://docs.docker.com/engine/swarm/swarm-tutorial/drain-node/
  - title: "Administer and maintain a swarm of Docker Engines"
    url: https://docs.docker.com/engine/swarm/admin_guide/
resources:
  - title: "docker node update"
    url: https://docs.docker.com/reference/cli/docker/node/update/
    kind: reference
    note: "Availability, labels and roles, all changed from a manager."
  - title: "docker node rm"
    url: https://docs.docker.com/reference/cli/docker/node/rm/
    kind: reference
    note: "Removing nodes, and when `--force` is needed."
  - title: "docker node ls"
    url: https://docs.docker.com/reference/cli/docker/node/ls/
    kind: reference
    note: "Every filter and format field of the node list."
  - title: "docker swarm leave"
    url: https://docs.docker.com/reference/cli/docker/swarm/leave/
    kind: reference
    note: "Leaving as a worker and as a manager, and what `--force` skips."
  - title: "Raft consensus in swarm mode"
    url: https://docs.docker.com/engine/swarm/raft/
    kind: docs
    note: "Why managers need a majority, and what that means for their number."
---

## The node list and a node's record

Every command in this lesson runs on a manager, node1, unless it goes through `ssh`. Start with what the swarm knows about its nodes:

```console runnable
$ docker node ls; docker node ls -f role=worker -q | wc -l; docker node ls -f name=node2 --format '{{.Hostname}} {{.Self}} {{.TLSStatus}} {{.EngineVersion}}'; docker node inspect --pretty node2 | sed '/^TLS Info/,$d'
ID                            HOSTNAME   STATUS    AVAILABILITY   MANAGER STATUS   ENGINE VERSION
rf88eqr7uhrl2xui8lqdcsi2u *   node1      Ready     Active         Leader           29.8.1
5vj1alj0h8z6pp92l5n5vi16r     node2      Ready     Active                          29.8.1
0g4vnannt0bnjqmsnspqxd4su     node3      Ready     Active                          29.8.1
2
node2 false Ready 29.8.1
ID:			5vj1alj0h8z6pp92l5n5vi16r
Hostname:              	node2
Joined at:             	2026-10-05 20:46:07.837371088 +0000 utc
Status:
 State:			Ready
 Availability:         	Active
 Address:		172.19.0.4
Platform:
 Operating System:	linux
 Architecture:		aarch64
Resources:
 CPUs:			4
 Memory:		1.926GiB
Plugins:
 Log:		awslogs, fluentd, gcplogs, gelf, journald, json-file, local, splunk, syslog
 Network:		bridge, host, ipvlan, macvlan, null, overlay
 Volume:		local
Engine Version:		29.8.1
```

- **`ID`**: the node's ID, given when it joined. **`*`** marks the node this CLI talks to, node1.
- **`STATUS`**: `Ready`, or `Down` when the managers stop hearing from it (below). `Unknown` and `Disconnected` also exist.
- **`AVAILABILITY`**: whether the scheduler may give it tasks: `Active`, `Pause` or `Drain`, the next section.
- **`MANAGER STATUS`**: empty for a worker; `Leader` or `Reachable` for a manager in good health, `Unreachable` for a manager the others cannot reach.
- **`ENGINE VERSION`**: each node's Docker Engine.
- **`-f role=worker -q`**: two IDs. The other filters are `id` (a prefix), `name` (part of the hostname), `label` (an engine label), `node.label`, and `membership` (`accepted` or `pending`).
- **`{{.Self}}`**, **`{{.TLSStatus}}`**, **`{{.EngineVersion}}`**: three of the format fields; `false` since node2 is not this node, and **`Ready`** since its certificate is signed by the current CA (`Needs Rotation` when it was signed by an older CA, the subject of this module's last lesson, on swarm security).
- **`docker node inspect --pretty node2`**: `Joined at`, the **`Status`** with **`Address: 172.19.0.4`**, the platform, **`Resources`** (4 CPUs and **`1.926GiB`**), the **`Plugins`** the engine has for logging, networking and volumes, and the engine version. The certificate details that follow were cut here.

`docker node ps` lists the tasks assigned to a node. Two services to work with, `web` with six replicas and `agent`, a global service:

```console runnable
$ docker service create --detach=false -q --name web --replicas 6 nginx:alpine >/dev/null; docker service create --detach=false -q --name agent --mode global busybox sleep infinity >/dev/null; docker node ps node2; docker node ps --format '{{.Name}} {{.Node}} {{.CurrentState}}'
ID             NAME                              IMAGE            NODE      DESIRED STATE   CURRENT STATE            ERROR     PORTS
nosp3a6ww3c3   agent.5vj1alj0h8z6pp92l5n5vi16r   busybox:latest   node2     Running         Running 5 seconds ago
3qutdltttxgp   web.1                             nginx:alpine     node2     Running         Running 12 seconds ago
wel6g9u6ccfv   web.4                             nginx:alpine     node2     Running         Running 12 seconds ago
agent.rf88eqr7uhrl2xui8lqdcsi2u node1 Running 5 seconds ago
web.3 node1 Running 12 seconds ago
web.6 node1 Running 12 seconds ago
```

- **`docker node ps node2`**: node2's tasks, with the same columns as `docker service ps`. **`agent.5vj1alj0h8z6pp92l5n5vi16r`**: a global task is named after the node's ID instead of a slot number.
- **`docker node ps`** with no node: **`self`**, node1 here. Several nodes can be named at once, and `-f` takes `name`, `id`, `label` and `desired-state`.

## Pause: no new work

A node's **availability** is set by a manager with `docker node update --availability`:

- **`active`**: the scheduler may give it tasks.
- **`pause`**: no new tasks, and those already there keep running.
- **`drain`**: no new tasks, and those already there are stopped and replaced elsewhere.

Pause node2, then add work:

```console runnable
$ docker node update --availability pause node2; docker node ls --format '{{.Hostname}} {{.Availability}}'; docker service scale -d web=9 >/dev/null; docker service create -d -q --name agent2 --mode global busybox sleep infinity >/dev/null; sleep 5; docker service ps -f desired-state=running --format '{{.Node}}' web | sort | uniq -c; docker node ps node2 -f desired-state=running --format '{{.Name}} {{.CurrentState}}' | sed 's/\.[a-z0-9]\{25\} / /'
node2
node1 Active
node2 Pause
node3 Active
      3 node1
      2 node2
      4 node3
agent Running 11 seconds ago
web.1 Running 18 seconds ago
web.4 Running 18 seconds ago
```

- **`node2`**: `docker node update` prints the node it changed.
- **`node2 Pause`**: in the list.
- **`3 node1`**, **`2 node2`**, **`4 node3`** after `docker service scale -d web=9`: the three new tasks went to node1 and node3; node2 kept its two. Pause is the `ReadyFilter` from the previous lesson: the node is not *available for new tasks*.
- **`agent2`**, a global service created while node2 is paused: no task on node2 (see the next listing). Its other tasks, **`agent`**, **`web.1`** and **`web.4`**, keep running there.

## Drain: move the work away

Before patching or rebooting node2, drain it. A container started on node2 with `docker run`, outside the swarm, comes along for the test:

```console runnable
$ ssh -n node2 docker run -d -q --name standalone busybox sleep infinity >/dev/null; docker node update --availability drain node2 >/dev/null; sleep 6; docker service ps -f node=node2 --format '{{.Name}} {{.DesiredState}} {{.CurrentState}}' web agent | sed 's/\.[a-z0-9]\{25\} / /'; docker service ps -f desired-state=running --format '{{.Node}}' web | sort | uniq -c; docker service ls --format '{{.Name}} {{.Mode}} {{.Replicas}}'; docker node ps node2 -f desired-state=running; ssh -n node2 "docker ps --format '{{.Names}} {{.Status}}'"
agent Shutdown Running 5 seconds ago
web.1 Shutdown Shutdown 4 seconds ago
web.4 Shutdown Shutdown 4 seconds ago
      5 node1
      4 node3
agent global 3/2
agent2 global 2/2
web replicated 9/9
ID        NAME      IMAGE     NODE      DESIRED STATE   CURRENT STATE   ERROR     PORTS
standalone Up 6 seconds
agent.5vj1alj0h8z6pp92l5n5vi16r.nosp3a6ww3c3kruzn32fk23r5 Up 17 seconds
```

- **`web.1 Shutdown Shutdown`**, **`web.4 Shutdown Shutdown`**: node2's replicated tasks stopped, and the orchestrator started replacements on the other nodes: **`5 node1`**, **`4 node3`**, still **`9/9`**.
- **`agent Shutdown Running 5 seconds ago`**: the global task on node2 is told to shut down and is **not** replaced elsewhere, since each node has its own. Its current state is still `Running`: `sleep infinity` ignores `SIGTERM`, so it stops only when the 10-second grace period ends.
- **`agent global 3/2`**: two nodes are eligible now, and three tasks still run while that one stops. The count corrects itself.
- **`docker node ps node2 -f desired-state=running`**: only the header, nothing node2 should run.
- **`standalone Up 6 seconds`**: the `docker run` container is untouched. From the docs:

> Setting a node to `Drain` does not remove standalone containers from that node, such as those created with `docker run`, `docker compose up`, or the Docker Engine API. A node's status, including `Drain`, only affects the node's ability to schedule swarm service workloads.

- **`agent.5vj1…nosp3a6w… Up 17 seconds`**: node2's own `docker ps` still shows the `agent` container, inside its grace period. It disappears a few seconds later.

The global orchestrator's rule for each node (from the source, swarmkit `manager/orchestrator/global/global.go`):

```go
func (g *Orchestrator) reconcileOneNode(ctx context.Context, node *api.Node) {
	if node.Spec.Availability == api.NodeAvailabilityDrain {
		log.G(ctx).Debugf("global orchestrator: node %s in drain state, shutting down its tasks", node.ID)
		g.foreachTaskFromNode(ctx, node, g.shutdownTask)
		return
	}

	if node.Status.State == api.NodeStatus_DOWN {
		log.G(ctx).Debugf("global orchestrator: node %s is down, shutting down its tasks", node.ID)
		g.foreachTaskFromNode(ctx, node, g.shutdownTask)
		return
	}

	if node.Spec.Availability == api.NodeAvailabilityPause {
		// the node is paused, so we won't add or update tasks
		return
	}
```

- **`NodeAvailabilityDrain`**: shut down the node's tasks.
- **`NodeStatus_DOWN`**: the same for a node the managers no longer hear from (below).
- **`NodeAvailabilityPause`**: return without adding anything, which is why `agent2` got no task on the paused node2.

So drain, then wait until `docker node ps <node> -f desired-state=running` is empty and the node's own `docker ps` shows nothing of the swarm's, then reboot.

A service with one replica is down between its old task stopping and the replacement starting: draining stops first, whatever the service's update order. One more reason to run at least two.

```command
id: drain-cmd
question: Stop giving node3 work and move its tasks elsewhere, before shutting it down.
accept: [docker node update --availability drain node3]
pattern: '^docker node update --availability[ =]drain node3$'
placeholder: docker node …
```

```quiz
id: global-drain
question: A global service runs one task on each of three nodes. You drain node2. What happens to the task on node2?
options:
  - text: It stops, and no task replaces it anywhere
    correct: true
  - text: It moves to node1
    why: "node1 already runs this service's task. A global service has one task per eligible node."
  - text: It keeps running, because global services ignore availability
    why: "`agent Shutdown`: draining stops global tasks too."
  - text: The service shows `2/2` at once
    why: "It showed `3/2` while the old task was still stopping."
explain: A global service runs one task on every node that may take tasks. Draining node2 removes it from that set, so its task stops and the service simply has one task fewer.
```

## Drain a manager

Managers run tasks too, unless drained. The docs advise it for production:

> However, because manager nodes use the Raft consensus algorithm to replicate data in a consistent way, they are sensitive to resource starvation. You should isolate managers in your swarm from processes that might block swarm operations like swarm heartbeat or leader elections.

```console runnable
$ ssh -n node2 docker rm -f -v standalone >/dev/null; docker node update --availability drain node1 >/dev/null; sleep 6; docker service ps -f desired-state=running --format '{{.Node}}' web | sort | uniq -c; docker node ls --format '{{.Hostname}} {{.Availability}} {{.ManagerStatus}}'; docker service ls --format '{{.Name}} {{.Replicas}}'
      9 node3
node1 Drain Leader
node2 Drain
node3 Active
agent 2/1
agent2 2/1
web 9/9
```

- **`9 node3`**: node1 and node2 are both drained now, so every `web` task runs on node3.
- **`node1 Drain Leader`**: node1 still leads the swarm. Availability is about tasks; the manager role is separate.
- **`agent 2/1`**, **`agent2 2/1`**: the global services shrank to node3, while node1's tasks finish stopping.
- **`web 9/9`**: `docker service ls` works as before; a drained manager still answers every command.

`docker swarm join --availability drain` and `docker swarm init --availability drain` set the availability as the node joins, for nodes meant to be managers only (shown at the end of this lesson).

## Back in service, and rebalancing

```console runnable
$ docker node update --availability active node1 >/dev/null; docker node update --availability active node2 >/dev/null; sleep 4; docker service ps -f desired-state=running --format '{{.Node}}' web | sort | uniq -c; docker service ls --format '{{.Name}} {{.Replicas}}'; docker service scale -d web=12 >/dev/null; sleep 5; docker service ps -f desired-state=running --format '{{.Node}}' web | sort | uniq -c
      9 node3
agent 4/3
agent2 4/3
web 9/9
      1 node1
      2 node2
      9 node3
```

- **`9 node3`** after both nodes are `active` again: nothing moved. The swarm **never moves a running task** just to even things out, because moving one means stopping it.
- **`agent 4/3`**, **`agent2 4/3`**: global services are the exception: a node that may take tasks again gets their tasks at once. Three are wanted, and an old one is still stopping.
- **`1 node1`**, **`2 node2`**, **`9 node3`** after `docker service scale -d web=12`: the three new tasks went to the empty nodes.

From the docs, when an active node gets work again:

> - during a service update to scale up
> - during a rolling update
> - when you set another node to `Drain` availability
> - when a task fails on another active node

To rebalance now, replace every task:

```console runnable
$ docker service update --detach=false -q --force web >/dev/null; docker service ps -f desired-state=running --format '{{.Node}}' web | sort | uniq -c; docker service inspect -f '{{.Spec.TaskTemplate.ForceUpdate}}' web
      4 node1
      4 node2
      4 node3
1
```

- **`docker service update --force web`**: an update with nothing changed. Each replacement is placed from scratch, so the tasks end **`4`**, **`4`**, **`4`**. It is a rolling update like any other, with the service's parallelism, delay and failure action ([[swarm-fundamentals]]).
- **`1`**: `--force` works by raising **`.Spec.TaskTemplate.ForceUpdate`**, a counter, so the spec changes.

The docs on why the swarm waits:

> If the swarm periodically shifted tasks to different nodes for the sake of balance, the clients using those tasks would be disrupted. The goal is to avoid disrupting running services for the sake of balance across the swarm.

```quiz
id: drain-vs-pause
question: You want node2 to stop receiving new tasks, but its running tasks must not move. Which availability?
options:
  - text: "`pause`"
    correct: true
  - text: "`drain`"
    why: "Drain also stops what is running there and starts it elsewhere."
  - text: "`active`"
    why: "Active nodes get new tasks."
  - text: "`docker swarm leave` on node2"
    why: "Leaving takes node2 out of the swarm, and its tasks with it."
explain: "`pause` stops new work only. `drain` also moves what is running, and global tasks on a drained node stop for good."
```

## A node stops without draining

Draining is polite. A crash, or an engine stopped without warning, is not. Stop node3's engine with `sudo sandbox-dockerd stop`, this sandbox's equivalent of `systemctl stop docker`, and time the swarm:

```console runnable
$ docker service ps -f desired-state=running --format '{{.Node}}' web | sort | uniq -c; s=$(date +%s); ssh -n node3 sudo sandbox-dockerd stop; echo "engine stopped after $(($(date +%s)-s)) s"; until [ "$(docker node inspect -f '{{.Status.State}}' node3)" = down ]; do sleep 0.5; done; echo "node3 down after $(($(date +%s)-s)) s"; docker node inspect -f '{{.Status.State}} {{.Status.Message}}' node3; until [ "$(docker service ps -f desired-state=running --format '{{.Node}} {{.CurrentState}}' web | grep -c Running)" = 12 ]; do sleep 0.5; done; echo "12 running again after $(($(date +%s)-s)) s"; docker service ps -f desired-state=running --format '{{.Node}}' web | sort | uniq -c; docker service ps -f node=node3 --format '{{.Name}} {{.DesiredState}} {{.CurrentState}}' web | sed 's/\.[a-z0-9]\{25\} / /' | head -4
      4 node1
      4 node2
      4 node3
engine stopped after 11 s
node3 down after 12 s
down heartbeat failure
12 running again after 15 s
      6 node1
      6 node2
web.1 Shutdown Shutdown 32 seconds ago
web.2 Shutdown Running 20 seconds ago
web.2 Shutdown Shutdown 21 seconds ago
web.3 Shutdown Shutdown 33 seconds ago
```

- **`engine stopped after 11 s`**: an engine that stops also stops its containers, and the `agent` task's `sleep infinity` ignores `SIGTERM`, so it waits out its 10-second stop timeout.
- **`node3 down after 12 s`**: counted from the same start. The managers marked node3 `Down`.
- **`down heartbeat failure`**: `.Status.State` and `.Status.Message`. Every node sends the managers a **heartbeat**; when none comes in time, the node is down.
- **`12 running again after 15 s`**: the orchestrator replaced node3's four tasks on node1 and node2, **`6`** and **`6`**.
- **`web.2 Shutdown Running 20 seconds ago`**: the managers set node3's tasks to `Shutdown`, but the **current** state is the last one node3 reported. Nobody can tell them otherwise until node3 returns.

The heartbeat's timing (from the source, swarmkit `manager/dispatcher/dispatcher.go` and `nodes.go`):

```go
const (
	// DefaultHeartBeatPeriod is used for setting default value in cluster config
	// and in case if cluster config is missing.
	DefaultHeartBeatPeriod       = 5 * time.Second
	defaultHeartBeatEpsilon      = 500 * time.Millisecond
	defaultGracePeriodMultiplier = 3
```

```go
func (s *nodeStore) Heartbeat(id, sid string) (time.Duration, error) {
	rn, err := s.GetWithSession(id, sid)
	if err != nil {
		return 0, err
	}
	period := s.periodChooser.Choose() // base period for node
	grace := period * s.gracePeriodMultiplierNormal
	rn.mu.Lock()
	rn.Heartbeat.Update(grace)
	rn.Heartbeat.Beat()
	rn.mu.Unlock()
	return period, nil
}
```

- **`DefaultHeartBeatPeriod = 5 * time.Second`**: a node is told to beat every 5 seconds (`--dispatcher-heartbeat` on `docker swarm init` or `docker swarm update` changes it), plus a random **epsilon** of up to 0.5 s so that nodes spread out.
- **`grace := period * s.gracePeriodMultiplierNormal`**: each heartbeat gives the node three periods, about 15 seconds, before the next one is due. The count starts at node3's **last** heartbeat, which can come several seconds before the engine starts to stop, so 12 seconds after `sudo sandbox-dockerd stop` is in line.

A node that stays down long enough loses its tasks for good:

```go
	// defaultNodeDownPeriod specifies the default time period we
	// wait before moving tasks assigned to down nodes to ORPHANED
	// state.
	defaultNodeDownPeriod = 24 * time.Hour
```

- **`24 * time.Hour`**: after a day `Down`, the node's tasks move to **`Orphaned`**, and the managers stop tracking them.

Start node3 again:

```console runnable
$ ssh -n node3 sudo sandbox-dockerd start; until [ "$(docker node inspect -f '{{.Status.State}}' node3)" = ready ]; do sleep 0.5; done; sleep 5; docker node ls --format '{{.Hostname}} {{.Status}} {{.Availability}}'; docker service ps -f node=node3 --format '{{.Name}} {{.DesiredState}} {{.CurrentState}}' web | sed 's/\.[a-z0-9]\{25\} / /' | head -4; ssh -n node3 "docker ps --format '{{.Names}}'" | sed 's/\.[a-z0-9]\{25\}$//'; docker service ps -f desired-state=running --format '{{.Node}}' web | sort | uniq -c; docker service rm web agent agent2 >/dev/null
node1 Ready Active
node2 Ready Active
node3 Ready Active
web.1 Shutdown Shutdown 5 seconds ago
web.2 Shutdown Shutdown 5 seconds ago
web.2 Shutdown Shutdown 5 seconds ago
web.3 Shutdown Shutdown 5 seconds ago
agent.0g4vnannt0bnjqmsnspqxd4su
agent2.0g4vnannt0bnjqmsnspqxd4su
      6 node1
      6 node2
```

- **`node3 Ready Active`**: back, and still `Active`. The swarm never drained it.
- **`web.1 Shutdown Shutdown 5 seconds ago`**: once node3 reported in, it learned that its tasks were to stop, stopped them, and said so.
- **`agent.0g4v…`**, **`agent2.0g4v…`**: node3's only containers now are global tasks. The global orchestrator shut down its old ones while it was down (the `NodeStatus_DOWN` rule above) and gives a node that is back new ones. No `web` task.
- **`6 node1`**, **`6 node2`**: `web` stays where it was moved.

## Promote and demote

Managers hold the swarm's state in a Raft log and vote on every change. One manager is a single point of failure; three survive the loss of one. `docker node promote` and `docker node demote` change a node's role (the docs: they "are convenience commands for `docker node update --role manager` and `docker node update --role worker` respectively"). The next run promotes both workers and then tries every demotion:

```console runnable
$ docker node promote node2 node3; docker node ls --format '{{.Hostname}} {{.ManagerStatus}}'; docker node demote node3; for i in $(seq 60); do [ "$(docker node ls -f role=manager --format '{{.ManagerStatus}}' | grep -c Reachable)" = 2 ] && break; sleep 1; done; docker node ls --format '{{.Hostname}} {{.ManagerStatus}}'; docker node promote node2; docker node update --role worker node3; docker node demote node2; docker node demote node1; docker node ls --format '{{.Hostname}} {{.ManagerStatus}}'
Node node2 promoted to a manager in the swarm.
Node node3 promoted to a manager in the swarm.
node1 Leader
node2
node3
Error response from daemon: rpc error: code = NotFound desc = can't find manager in raft memberlist
node1 Leader
node2 Reachable
node3 Reachable
Node 5vj1alj0h8z6pp92l5n5vi16r is already a manager.
node3
Manager node2 demoted in the swarm.
Error response from daemon: rpc error: code = FailedPrecondition desc = can't remove member from the raft: this would result in a loss of quorum
node1 Leader
node2
node3
```

- **`Node node2 promoted to a manager in the swarm.`**: one line per node, in the docs' words.
- **`node2`**, **`node3`** with an empty manager status, right after: the role is changed in the store at once, but each node still has to get a manager certificate, start its manager and join the Raft cluster.
- **`can't find manager in raft memberlist`**: `docker node demote node3` in that moment is refused with `NotFound`. A demotion needs the node in the Raft member list.
- **`node2 Reachable`**, **`node3 Reachable`**: a few seconds later both are full managers.
- **`Node 5vj1alj0h8z6pp92l5n5vi16r is already a manager.`**: promoting a manager again changes nothing and names it by ID.
- **`node3`**: `docker node update --role worker node3`, the long form of `demote`, prints the node like any `docker node update`.
- **`Manager node2 demoted in the swarm.`**: the second demotion.
- **`can't remove member from the raft: this would result in a loss of quorum`**: demoting node1 too, while node2 and node3 are still leaving the Raft cluster, would leave it without a majority.
- **`node1 Leader`**, **`node2`**, **`node3`**: one manager left.

The checks a demotion goes through (from the source, swarmkit `manager/controlapi/node.go`):

```go
		// Demotion sanity checks.
		if node.Spec.DesiredRole == api.NodeRoleManager && request.Spec.DesiredRole == api.NodeRoleWorker {
			// Check for manager entries in Store.
			managers, err := store.FindNodes(tx, store.ByRole(api.NodeRoleManager))
			if err != nil {
				return status.Errorf(codes.Internal, "internal store error: %v", err)
			}
			if len(managers) == 1 && managers[0].ID == node.ID {
				return status.Errorf(codes.FailedPrecondition, "attempting to demote the last manager of the swarm")
			}

			// Check for node in memberlist
			if member = s.raft.GetMemberByNodeID(request.NodeID); member == nil {
				return status.Errorf(codes.NotFound, "can't find manager in raft memberlist")
			}

			// Quorum safeguard
			if !s.raft.CanRemoveMember(member.RaftID) {
				return status.Errorf(codes.FailedPrecondition, "can't remove member from the raft: this would result in a loss of quorum")
			}
		}
```

- **`len(managers) == 1 && managers[0].ID == node.ID`**: the last manager can never be demoted: **`attempting to demote the last manager of the swarm`**. node1 did not get this message because, in that moment, the store still had node2 and node3 as managers.
- **`s.raft.GetMemberByNodeID`**: the `can't find manager in raft memberlist` above.
- **`s.raft.CanRemoveMember`**: the quorum check that refused node1.

The safe order for replacing a manager is to promote the new one first, wait until it is `Reachable`, and only then demote the old one.

```quiz
id: promote-first
question: "A swarm has three managers. One machine must be retired for good, and a worker, node4, is to replace it. Which order keeps the swarm safest?"
options:
  - text: Promote node4, wait until it is Reachable, then demote the old manager, let it leave and remove it
    correct: true
  - text: Demote the old manager first, then promote node4
    why: "For a while the swarm runs on two managers, and losing one more then loses the majority."
  - text: Run `docker swarm leave --force` on the old manager, then promote node4
    why: "Leaving with `--force` leaves an unreachable member in the Raft cluster: three members with one gone."
  - text: Promote node4 and demote the old manager in the same command
    why: "There is no such command, and a demotion right after a promotion fails with `can't find manager in raft memberlist`."
explain: "Add first, remove second. With four managers for a moment, one can go and three remain."
```

## Leave the swarm

A node leaves with `docker swarm leave`, run on the node itself. On a manager, it is refused:

```console runnable
$ docker node promote node2 node3 >/dev/null; for i in $(seq 60); do [ "$(docker node ls -f role=manager --format '{{.ManagerStatus}}' | grep -c Reachable)" = 2 ] && break; sleep 1; done; ssh -n node3 docker swarm leave; echo "exit $?"; docker node rm node3
Error response from daemon: You are attempting to leave the swarm on a node that is participating as a manager. The only way to restore a swarm that has lost consensus is to reinitialize it with `--force-new-cluster`. Use `--force` to suppress this message.
exit 1
Error response from daemon: rpc error: code = FailedPrecondition desc = node 0g4vnannt0bnjqmsnspqxd4su is a cluster manager and is a member of the raft cluster. It must be demoted to worker before removal
```

- **`You are attempting to leave the swarm on a node that is participating as a manager.`**, then the advice to use `--force-new-cluster` if consensus is lost and **`Use --force to suppress this message.`**
- **`exit 1`**: the command fails.
- **`node … is a cluster manager and is a member of the raft cluster. It must be demoted to worker before removal`**: `docker node rm node3`, from node1, also refuses while node3 is a manager.

The message is built by the daemon (from the source, `daemon/cluster/swarm.go` and `utils.go`):

```go
	if state.IsManager() && !force {
		msg := "You are attempting to leave the swarm on a node that is participating as a manager. "
		if state.IsActiveManager() {
			active, reachable, unreachable, err := managerStats(state.controlClient, state.NodeID())
			if err == nil {
				if active && removingManagerCausesLossOfQuorum(reachable, unreachable) {
					if isLastManager(reachable, unreachable) {
						msg += "Removing the last manager erases all current state of the swarm. Use `--force` to ignore this message. "
						return errors.WithStack(notAvailableError(msg))
					}
					msg += fmt.Sprintf("Removing this node leaves %v managers out of %v. Without a Raft quorum your swarm will be inaccessible. ", reachable-1, reachable+unreachable)
				}
			}
		} else {
			msg += "Doing so may lose the consensus of your cluster. "
		}

		msg += "The only way to restore a swarm that has lost consensus is to reinitialize it with `--force-new-cluster`. Use `--force` to suppress this message."
```

```go
func removingManagerCausesLossOfQuorum(reachable, unreachable int) bool {
	return reachable-2 <= unreachable
}

func isLastManager(reachable, unreachable int) bool {
	return reachable == 1 && unreachable == 0
}
```

- **`removingManagerCausesLossOfQuorum(reachable, unreachable)`**: true when `reachable-2 <= unreachable`. With three reachable managers and none unreachable, `1 <= 0` is false, so the plain message above. With one of three already unreachable, the warning adds **`Removing this node leaves 1 managers out of 3. Without a Raft quorum your swarm will be inaccessible.`**
- **`isLastManager`**: a lone manager gets **`Removing the last manager erases all current state of the swarm.`**
- **`Doing so may lose the consensus of your cluster.`**: when the manager cannot even count, because it is not an active manager.

`--force` skips all of this. From the docs:

> However, this does not reconfigure the swarm to ensure that there are enough managers to maintain a quorum in the swarm. The safe way to remove a manager from a swarm is to demote it to a worker and then direct it to leave the quorum without using `--force`. Only use `--force` in situations where the swarm will no longer be used after the manager leaves, such as in a single-node swarm.

What happens when a manager leaves by force anyway:

```console runnable
$ ssh -n node3 docker swarm leave --force; sleep 2; docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'; s=$(date +%s); until [ "$(docker node inspect -f '{{.ManagerStatus.Reachability}}' node3)" = unreachable ] && [ "$(docker node inspect -f '{{.Status.State}}' node3)" = down ]; do sleep 0.5; done; echo "after $(($(date +%s)-s)) s:"; docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'; docker service create -d -q --name probe busybox sleep infinity >/dev/null && echo 'the swarm still answers'; docker service rm probe >/dev/null
Node left the swarm.
node1 Ready Leader
node2 Ready Reachable
node3 Ready Unreachable
after 9 s:
node1 Ready Leader
node2 Ready Reachable
node3 Down Unreachable
the swarm still answers
```

- **`Node left the swarm.`**: node3 is out, as far as node3 is concerned.
- **`node3 Ready Unreachable`**: the other managers lost a Raft member at once, but have not missed a heartbeat yet.
- **`after 9 s:`** **`node3 Down Unreachable`**: down, and still a member. The Raft cluster now has three members with two reachable: one more failure and there is no majority.
- **`the swarm still answers`**: a service could still be created, since two of three is a majority.

Repair it the long way:

```console runnable
$ docker node rm node3; docker node demote node3; docker node rm node3; docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'; docker node inspect -f '{{len .Spec.Labels}}' node1 >/dev/null
Error response from daemon: rpc error: code = FailedPrecondition desc = node 0g4vnannt0bnjqmsnspqxd4su is a cluster manager and is a member of the raft cluster. It must be demoted to worker before removal
Manager node3 demoted in the swarm.
node3
node1 Ready Leader
node2 Ready Reachable
```

- **`docker node rm node3`**: still refused; the departed node is still a Raft member.
- **`Manager node3 demoted in the swarm.`**: demoting removes it from the Raft cluster.
- **`node3`**: then `docker node rm` works and prints the name it was given (the docs show `Node swarm-node-02 removed from swarm`; Docker 29.8.1 prints only the name).
- **`node1 Ready Leader`**, **`node2 Ready Reachable`**: two managers now. Two managers survive no failure at all, so promote a third soon (the next lesson shows why).

The polite way, for a manager that is to leave:

```console runnable
$ id2=$(docker node inspect -f '{{.ID}}' node2); docker node demote node2; ssh -n node2 docker swarm leave; docker node rm node2; s=$(date +%s); until [ "$(docker node inspect -f '{{.Status.State}}' node2)" = down ]; do sleep 0.5; done; echo "node2 down after $(($(date +%s)-s)) s"; docker node rm node2; ssh -n node2 docker swarm join --token $(docker swarm join-token -q worker) node1:2377; ssh -n node3 docker swarm join --availability drain --token $(docker swarm join-token -q worker) node1:2377; docker node ls --format '{{.Hostname}} {{.Status}} {{.Availability}}'; echo "node2 was $id2, is now $(docker node inspect -f '{{.ID}}' node2)"
Manager node2 demoted in the swarm.
Node left the swarm.
Error response from daemon: rpc error: code = FailedPrecondition desc = node 5vj1alj0h8z6pp92l5n5vi16r is not down and can't be removed
node2 down after 13 s
node2
This node joined a swarm as a worker.
This node joined a swarm as a worker.
node1 Ready Active
node2 Ready Active
node3 Ready Drain
node2 was 5vj1alj0h8z6pp92l5n5vi16r, is now kvq9xxd3h5gj1sv19qbxcyu58
```

- **`Manager node2 demoted in the swarm.`**, **`Node left the swarm.`**: demote first, then leave without `--force`.
- **`node … is not down and can't be removed`**: a node that has just left is still `Ready` in the managers' list until its heartbeat runs out.
- **`node2 down after 13 s`**, then **`node2`**: removed.
- **`This node joined a swarm as a worker.`** twice: node2 and node3 join again. node3 joins with **`--availability drain`**, so it arrives as **`node3 Ready Drain`**: the way to add a node that should not get tasks yet, or a manager that should never run any.
- **`node2 was 5vj1…, is now kvq9…`**: a node that rejoins is a new node with a new ID. Labels and availability set on the old record are gone.

## Remove a node by force

When a node is lost, or must not come back because it is compromised, `docker node rm --force` removes it while it is still `Ready`. A new swarm with `web` on three nodes, at most one replica per node:

```console runnable
$ docker service create --detach=false -q --name web --replicas 3 --replicas-max-per-node 1 nginx:alpine >/dev/null; docker node rm node2; docker node rm --force node2; docker node ls --format '{{.Hostname}}'; sleep 6; docker service ps --format '{{.Name}} {{.Node}} {{.DesiredState}} {{.CurrentState}}' web; for i in 1 2 3 4 5 6; do ssh -n node2 "docker info -f '{{.Swarm.LocalNodeState}} {{.Swarm.Error}}'"; sleep 5; done | uniq; ssh -n node2 "docker ps --format '{{.Names}} {{.Status}}'" | sed 's/\.[a-z0-9]\{25\} / /'
Error response from daemon: rpc error: code = FailedPrecondition desc = node n4w4sk1y54sbiw4db4iu4mzfe is not down and can't be removed
node2
node1
node3
web.1  Running Pending 5 seconds ago
web.1 n4w4sk1y54sbiw4db4iu4mzfe Shutdown Orphaned 6 seconds ago
web.2 node3 Running Running 11 seconds ago
web.3 node1 Running Running 11 seconds ago
active
```

- **`node n4w4… is not down and can't be removed`**: without `--force`, node2 is refused because it is up.
- **`node2`**: with `--force`, it is gone from the list.
- **`web.1  Running Pending`**: the replacement for node2's task has no node yet: node1 and node3 already have one replica each, the maximum.
- **`web.1 n4w4… Shutdown Orphaned`**: the old task, shown with node2's ID because the record of the node is gone. **`Orphaned`** is the state a removed node's tasks are put in.
- **`active `**: node2's own engine still reports itself `active` in a swarm, without an error, for the 30 seconds watched.
- No container listed by node2's `docker ps`: its `web` container is gone.

The removal in the source (`manager/controlapi/node.go`):

```go
		if node.Spec.DesiredRole == api.NodeRoleManager {
			if s.raft == nil {
				return status.Errorf(codes.FailedPrecondition, "node %s is a manager but cannot access node information from the raft memberlist", request.NodeID)
			}
			if member := s.raft.GetMemberByNodeID(request.NodeID); member != nil {
				return status.Errorf(codes.FailedPrecondition, "node %s is a cluster manager and is a member of the raft cluster. It must be demoted to worker before removal", request.NodeID)
			}
		}
		if !request.Force && node.Status.State == api.NodeStatus_READY {
			return status.Errorf(codes.FailedPrecondition, "node %s is not down and can't be removed", request.NodeID)
		}
```

```go
		if task.Status.State < api.TaskStateCompleted {
			task.Status = api.TaskStatus{
				Timestamp: gogotypes.TimestampNow(),
				State:     api.TaskStateOrphaned,
				Message:   "Task belonged to a node that has been deleted",
			}
			store.UpdateTask(tx, task)
		}
```

- **`node.Spec.DesiredRole == api.NodeRoleManager`**: a manager still in the Raft member list is never removed, `--force` or not.
- **`!request.Force && node.Status.State == api.NodeStatus_READY`**: `--force` skips only the "not down" check.
- **`api.TaskStateOrphaned`** with **`"Task belonged to a node that has been deleted"`**: every task of the node that has not finished yet. The same happens to the tasks of a node that stays `Down` for 24 hours.

And in between, the node's certificate (from the same function):

```go
		if cluster.BlacklistedCertificates == nil {
			cluster.BlacklistedCertificates = make(map[string]*api.BlacklistedCertificate)
		}
		cluster.BlacklistedCertificates[node.ID] = blacklistedCert
```

- **`cluster.BlacklistedCertificates[node.ID]`**: the removed node's ID goes on the cluster's list of blacklisted certificates, with the certificate's expiry date, so the managers refuse that certificate from now on.

To use node2 again, leave on node2 and join with a token:

```console runnable
$ ssh -n node2 docker swarm leave; ssh -n node2 "docker ps -a --format '{{.Names}}'" | wc -l; ssh -n node2 docker swarm join --token $(docker swarm join-token -q worker) node1:2377; docker node ls --format '{{.Hostname}} {{.Status}}'; docker service rm web >/dev/null
Node left the swarm.
0
This node joined a swarm as a worker.
node1 Ready
node2 Ready
node3 Ready
```

- **`Node left the swarm.`**: node2 forgets the swarm it was removed from.
- **`0`**: no container left on node2.
- **`This node joined a swarm as a worker.`**, and three nodes again.

```quiz
id: leave-manager
question: "A manager in a three-manager swarm is to be retired. What is the clean sequence?"
options:
  - text: "`docker node demote`, then `docker swarm leave` on it, then `docker node rm` once it is Down"
    correct: true
  - text: "`docker swarm leave --force` on it, then `docker node rm`"
    why: "`docker node rm` refuses while it is still a Raft member, and the swarm runs with a missing member until you demote it."
  - text: "`docker node rm --force` from another manager"
    why: "A manager in the Raft member list is never removed, even with `--force`."
  - text: "`docker node update --availability drain` on it"
    why: "Drain moves its tasks. It stays a manager."
explain: Demote it so the Raft cluster shrinks cleanly, let it leave, then remove the down node from the list.
```

## Plugins every node needs

Tasks only go to nodes that have the plugins they use. A volume driver nobody installed:

```console runnable
$ docker service create -d -q --name vol --mount type=volume,source=data,target=/v,volume-driver=nope busybox sleep infinity >/dev/null; sleep 4; docker service ps --no-trunc --format '{{.Name}} {{.CurrentState}} | {{.Error}}' vol; docker node inspect -f '{{json .Description.Engine.Plugins}}' node2; docker service rm vol >/dev/null
vol.1 Pending 3 seconds ago | "no suitable node (missing plugin on 3 nodes)"
[{"Type":"Log","Name":"awslogs"},{"Type":"Log","Name":"fluentd"},{"Type":"Log","Name":"gcplogs"},{"Type":"Log","Name":"gelf"},{"Type":"Log","Name":"journald"},{"Type":"Log","Name":"json-file"},{"Type":"Log","Name":"local"},{"Type":"Log","Name":"splunk"},{"Type":"Log","Name":"syslog"},{"Type":"Network","Name":"bridge"},{"Type":"Network","Name":"host"},{"Type":"Network","Name":"ipvlan"},{"Type":"Network","Name":"macvlan"},{"Type":"Network","Name":"null"},{"Type":"Network","Name":"overlay"},{"Type":"Volume","Name":"local"}]
```

- **`no suitable node (missing plugin on 3 nodes)`**: the scheduler's `PluginFilter` from the previous lesson, on every node.
- **`.Description.Engine.Plugins`**: the plugins each node reported: log drivers, network drivers, and the `local` volume driver only.

From the docs:

> If your swarm service relies on one or more plugins, these plugins need to be available on every node where the service could potentially be deployed. You can manually install the plugin on each node or script the installation.

and

> There is currently no way to deploy a plugin to a swarm using the Docker CLI or Docker Compose. In addition, it is not possible to install plugins from a private repository.

The Engine API can: a service whose task template holds a `PluginSpec` instead of a `ContainerSpec` installs a plugin on its nodes.

## Changing a mount in place

A task stuck on a missing driver needs its mount replaced, not its service recreated. `docker service update` takes `--mount-add` and `--mount-rm`, and the obvious combination of the two is a trap:

```console runnable
$ docker service inspect -f '{{json .Spec.TaskTemplate.ContainerSpec.Mounts}}' files
[{"Type":"volume","Source":"data","Target":"/v","VolumeOptions":{"DriverConfig":{"Name":"nope"}}}]
$ docker service update -d --mount-rm /v --mount-add type=volume,source=data,target=/v files; docker service inspect -f '{{json .Spec.TaskTemplate.ContainerSpec.Mounts}}' files
files
null
```

The mount is gone entirely. **In one update, `--mount-rm` is applied after `--mount-add`**, and here both name the same target `/v`, so the removal takes away the mount the addition just made. The flags are not a sequence you write in the order you want things to happen.

`--mount-add` on its own is enough, because a mount added at a target that already has one replaces it:

```console runnable
$ docker service update -d --mount-add type=volume,source=data,target=/v files; docker service inspect -f '{{json .Spec.TaskTemplate.ContainerSpec.Mounts}}' files
files
[{"Type":"volume","Source":"data","Target":"/v"}]
$ docker service ls --filter name=files --format '{{.Replicas}}'
1/1
```

- **No `volume-driver=`**: the mount uses `local`, which every node has, so the `PluginFilter` lets the task through and it starts.
- **`VolumeOptions` is gone** rather than merged with what was there: an added mount replaces the whole mount, not the fields you mention.

So keep `--mount-rm` for a mount you want gone, or for a *different* target than the one you are adding. Two separate updates, `--mount-rm /v` and then `--mount-add ...target=/v`, reach the same place as the single `--mount-add`; the service just reconverges twice.

### A name the driver will not take

A mount spec is accepted when you write it and validated when a node acts on it, so an unusable volume name surfaces as a rejected task rather than a CLI error:

```console runnable
$ docker service update -d --mount-add type=volume,source=v,target=/v files >/dev/null; sleep 8; docker service ps --no-trunc --format '{{.CurrentState}} | {{.Error}}' files | head -1
Rejected 2 seconds ago | "create v: volume name is too short, names should be at least two alphanumeric characters"
```

`v` is a perfectly legal mount source as far as the API is concerned. It is the `local` driver that refuses it, on the node, when it tries to create the volume — which is why the state is **`Rejected`** and not `Pending`: the scheduler did find a node, and the node turned the task down. Volume names need at least two alphanumeric characters.

```mistakes
- **Expecting a rebalance** after a node comes back. The swarm places only new tasks there, and global tasks. Use `docker service update --force` when the spread matters.
- **Rebooting without draining.** The tasks come back elsewhere only after the node misses its heartbeats, about 15 seconds, and connections to them break mid-request.
- **Draining a node to keep its global tasks.** Drain shuts global tasks down. `pause` keeps everything that runs there.
- **Expecting drain to stop `docker run` containers.** Availability only concerns swarm tasks.
- **Leaving a manager with `--force`.** It stays in the Raft cluster as an unreachable member until it is demoted, and the swarm is one failure closer to losing its majority.
- **Removing a node without leaving it first.** `docker node rm --force` works, but the node itself keeps believing it is in the swarm until `docker swarm leave` is run on it.
- **Expecting a rejoined node to keep its labels.** It joins as a new node with a new ID.
- **Writing `--mount-rm` and `--mount-add` for the same target in one update.** `--mount-rm` is applied last, so it takes away the mount just added and the service is left with none. `--mount-add` alone replaces a mount at that target.
- **Reading `Rejected` as a scheduling problem.** `Pending` means no node was chosen; `Rejected` means one was, and it refused the task - an invalid volume name, for instance.
- **Demoting right after promoting**, or stopping a new manager before it is `Reachable`. It has not joined the Raft cluster yet, so it adds nothing to the quorum.
```

## Practice

```task
id: drain-node
title: Maintenance on node2
goal: |
  A service **web** runs 3 replicas. Drain **node2** so its task moves to the other nodes, and make sure web still runs all 3.
hints: ["`docker node update --availability …`"]
setup: |
  @include shared/cluster.sh
  docker service inspect web >/dev/null 2>&1 || docker service create -q --name web --replicas 3 --publish 8080:80 nginx:alpine >/dev/null
  docker node update --availability active node2 >/dev/null
checks:
  - name: node2 is drained
    run: docker node inspect -f '{{.Spec.Availability}}' node2
    expect: drain
  - name: No task of web runs on node2
    run: docker service ps web -f desired-state=running --format '{{.Node}}' | grep -c node2
    expect: "0"
  - name: web still runs 3 of 3
    run: docker service ls --filter name=web --format '{{.Replicas}}'
    expect: 3/3
    within: 30
solution: docker node update --availability drain node2
```

```task
id: back-in-service
title: Back in service, rebalanced
goal: |
  Make **node2** active again, then rebalance **web** so that node2 runs one of its tasks again.
hints: ["The swarm does not move tasks by itself. `docker service update --force` replaces them."]
setup: |
  @include shared/cluster.sh
  # without the last task's web, start from where it ended: node2 drained, web elsewhere
  if ! docker service inspect web >/dev/null 2>&1; then
    docker node update --availability drain node2 >/dev/null
    docker service create -q --name web --replicas 3 --publish 8080:80 nginx:alpine >/dev/null
  fi
checks:
  - name: node2 is active
    run: docker node inspect -f '{{.Spec.Availability}}' node2
    expect: active
  - name: A task of web runs on node2
    run: docker service ps web -f desired-state=running --format '{{.Node}} {{.CurrentState}}' | grep -c '^node2 Running'
    match: '[1-9]'
    within: 30
solution: |
  docker node update --availability active node2
  docker service update --force web
```

```task
id: pause-node
title: No new work, keep the old
goal: |
  A global service **agent** runs a task on every node. node3 is about to be investigated: it must get **no new tasks**, but its **agent** task has to keep running.
hints: ["Drain would shut the global task down."]
setup: |
  @include shared/cluster.sh
  docker node update --availability active node3 >/dev/null
  docker service inspect agent >/dev/null 2>&1 || docker service create -d -q --name agent --mode global busybox sleep infinity >/dev/null
  for i in $(seq 60); do docker service ps agent -f node=node3 -f desired-state=running --format '{{.CurrentState}}' | grep -q '^Running' && break; sleep 1; done
checks:
  - name: node3 takes no new tasks
    run: docker node inspect -f '{{.Spec.Availability}}' node3
    expect: pause
  - name: The agent task on node3 still runs
    run: docker service ps agent -f node=node3 -f desired-state=running --format '{{.CurrentState}}' | grep -c '^Running'
    expect: "1"
solution: docker node update --availability pause node3
```

```task
id: three-managers
title: Three managers
goal: Promote **node2** and **node3**, so the swarm has three managers and survives losing one.
hints: ["`docker node promote` takes several nodes at once."]
setup: |
  @include shared/cluster.sh
checks:
  - name: node2 and node3 are managers
    run: docker node ls -f role=manager --format '{{.Hostname}}' | sort | tr '\n' ' '
    expect: node1 node2 node3
  - name: All three are reachable, one of them the leader
    run: docker node ls -f role=manager --format '{{.ManagerStatus}}' | sort | tr '\n' ' '
    expect: Leader Reachable Reachable
    within: 30
solution: docker node promote node2 node3
```

```task
id: forced-leave
title: A manager that left by force
goal: |
  Someone ran `docker swarm leave --force` on **node3**, a manager. The swarm still counts it as an unreachable manager. Clean up: get node3's old entry out of the Raft cluster and the node list, then make node3 join again **as a worker**, so the list shows node1, node2 and node3, all Ready, and every manager is reachable.
hints:
  - "A manager entry has to be demoted before `docker node rm` accepts it."
  - "`docker node rm` refuses a node that is still Ready, unless it is down or you add `--force`."
  - "The join command: `ssh node3 docker swarm join --token $(docker swarm join-token -q worker) node1:2377`"
setup: |
  @include shared/cluster.sh
  docker node promote node2 node3 >/dev/null 2>&1
  for i in $(seq 60); do [ "$(docker node ls -f role=manager --format '{{.ManagerStatus}}' | grep -c Reachable)" = 2 ] && break; sleep 1; done
  ssh -n node3 docker swarm leave --force >/dev/null
checks:
  - name: node3 is in the swarm again
    run: ssh -n node3 docker info -f '{{.Swarm.LocalNodeState}}'
    expect: active
  - name: Three nodes listed, all Ready
    run: docker node ls --format '{{.Hostname}} {{.Status}}' | sort | tr '\n' ' '
    expect: node1 Ready node2 Ready node3 Ready
    within: 20
  - name: node3 is a worker
    run: docker node ls -f name=node3 --format '{{.ManagerStatus}}x'
    expect: x
  - name: Every manager is reachable
    run: docker node ls -f role=manager --format '{{.ManagerStatus}}' | sort | tr '\n' ' '
    expect: Leader Reachable
solution: |
  docker node demote node3
  docker node rm --force node3
  ssh node3 docker swarm join --token $(docker swarm join-token -q worker) node1:2377
```

```task
id: retire-node
title: Retire node3
goal: |
  node3 is being replaced. Remove it from the swarm cleanly: demote it if it is a manager, make it leave, and delete its entry, so `docker node ls` lists only node1 and node2.
hints:
  - Run `docker swarm leave` on node3 with `ssh node3 …`.
  - "`docker node rm` works once node3 shows `Down`, about ten seconds after it leaves."
setup: |
  @include shared/cluster.sh
checks:
  - name: node3 has left the swarm
    run: ssh -n node3 docker info -f '{{.Swarm.LocalNodeState}}'
    expect: inactive
  - name: The swarm lists node1 and node2 only
    run: docker node ls --format '{{.Hostname}}' | sort | tr '\n' ' '
    expect: node1 node2
  - name: Every manager left is reachable
    run: docker node ls -f role=manager --format '{{.ManagerStatus}}' | grep -cv -e Leader -e Reachable
    expect: "0"
solution: |
  docker node demote node3
  ssh node3 docker swarm leave
  until docker node ls --format '{{.Hostname}} {{.Status}}' | grep -q 'node3 Down'; do sleep 1; done
  docker node rm node3
```

```task
id: local-volume
title: A driver nobody has
goal: |
  The service **files** mounts a volume **data** at **/v** with a volume driver called **nope**, which no node has, so its task waits forever. Keep the mount, at the same target, but with the default **local** driver, so the service runs.
hints:
  - "A `--mount-add` at a target that already has a mount replaces it, so you do not need `--mount-rm` here at all."
  - "A `--mount-add` without `volume-driver=` uses `local`."
setup: |
  @include shared/cluster.sh
  docker service inspect files >/dev/null 2>&1 || docker service create -d -q --name files --mount type=volume,source=data,target=/v,volume-driver=nope busybox sleep infinity >/dev/null
checks:
  - name: The service still mounts v at /v
    run: docker service inspect -f '{{range .Spec.TaskTemplate.ContainerSpec.Mounts}}{{.Source}}:{{.Target}}{{end}}' files
    expect: data:/v
  - name: Its task runs
    run: docker service ls --filter name=files --format '{{.Replicas}}'
    expect: 1/1
    within: 30
solution: docker service update --mount-add type=volume,source=data,target=/v files
```
