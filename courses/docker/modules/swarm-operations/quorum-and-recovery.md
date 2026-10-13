---
id: quorum-and-recovery
title: Quorum and recovery
summary: Managers agree on every change through Raft, and only a majority can agree. Read a manager's Raft settings, stop the leader and time the election, lose the majority and see what still runs and what fails, cut a manager off the network and watch it catch up, learn which demotions the swarm refuses and why two managers are worse than one, and bring a swarm without a quorum back with `--force-new-cluster`.
minutes: 35
objectives:
  - Read a manager's Raft status in `docker node ls`, `docker node inspect` and `docker info`
  - Explain how long a leader election takes, and why every node turns `Unknown` after one
  - Explain quorum, and why managers come in odd numbers
  - Recognise a swarm without a quorum by its two errors, and say what still runs
  - Predict which demotions the swarm refuses
  - Recover with `docker swarm init --force-new-cluster`, and say what it keeps
sources:
  - title: "Administer and maintain a swarm of Docker Engines"
    url: https://docs.docker.com/engine/swarm/admin_guide/
  - title: "Raft consensus in swarm mode"
    url: https://docs.docker.com/engine/swarm/raft/
  - title: "How nodes work"
    url: https://docs.docker.com/engine/swarm/how-swarm-mode-works/nodes/
resources:
  - title: "docker swarm init: --force-new-cluster"
    url: https://docs.docker.com/reference/cli/docker/swarm/init/#force-new-cluster
    kind: reference
    note: "Restarting a manager as a swarm of one, with its data."
  - title: "Raft"
    url: https://raft.github.io/
    kind: reference
    note: "An interactive picture of leader election and log replication."
  - title: "In Search of an Understandable Consensus Algorithm"
    url: https://raft.github.io/raft.pdf
    kind: article
    note: "The Raft paper. Section 5 explains elections and why a majority is needed."
  - title: "swarmkit: the Raft node"
    url: https://github.com/moby/swarmkit/blob/master/manager/state/raft/raft.go
    kind: tool
    note: "Ticks, the election timeout, the lost-quorum error and the removal check."
---

## Failing on purpose

To see failures, you need to cause them. In this sandbox, `sudo sandbox-dockerd stop` stops a node's Docker Engine and keeps it stopped, as `systemctl stop docker` or a crash would, and `sudo sandbox-dockerd start` starts it again. From node1, run it on another node with ssh, as in `ssh node3 sudo sandbox-dockerd stop`. The machine stays up, so you can still `ssh` into it. For the swarm, the node is gone.

The previous lesson stopped a **worker**: after about 15 seconds without a heartbeat, the managers marked it `Down` and started its tasks elsewhere. This lesson is about the **managers**.

## Three managers

```console runnable
$ docker node promote node2 node3; for i in $(seq 60); do [ "$(docker node ls -f role=manager --format '{{.ManagerStatus}}' | grep -c Reachable)" = 2 ] && break; sleep 1; done; docker node ls; docker node inspect -f '{{.Description.Hostname}} {{json .ManagerStatus}}' node1 node2 node3; docker info 2>/dev/null | sed -n '/^ Swarm:/,/^ Runtimes:/p' | grep -v -e '^ Runtimes:' -e 'NodeID' -e 'ClusterID'
Node node2 promoted to a manager in the swarm.
Node node3 promoted to a manager in the swarm.
ID                            HOSTNAME   STATUS    AVAILABILITY   MANAGER STATUS   ENGINE VERSION
gjfw75024ko5rx5c1huhjab27 *   node1      Ready     Active         Leader           29.8.1
0umtngkimw0cm99aoifalva45     node2      Ready     Active         Reachable        29.8.1
iz6jhhy0l0yk7zkgcrav6xa7i     node3      Ready     Active         Reachable        29.8.1
node1 {"Leader":true,"Reachability":"reachable","Addr":"172.19.0.3:2377"}
node2 {"Reachability":"reachable","Addr":"172.19.0.4:2377"}
node3 {"Reachability":"reachable","Addr":"172.19.0.5:2377"}
 Swarm: active
  Is Manager: true
  Managers: 3
  Nodes: 3
  Data Path Port: 4789
  Orchestration:
   Task History Retention Limit: 5
  Raft:
   Snapshot Interval: 10000
   Number of Old Snapshots to Retain: 0
   Heartbeat Tick: 1
   Election Tick: 10
  Dispatcher:
   Heartbeat Period: 5 seconds
  CA Configuration:
   Expiry Duration: 3 months
   Force Rotate: 0
  Autolock Managers: false
  Root Rotation In Progress: false
  Node Address: 172.19.0.3
  Manager Addresses:
   172.19.0.3:2377
   172.19.0.4:2377
   172.19.0.5:2377
```

- **`Leader`**, **`Reachable`**, **`Reachable`**: three managers. One is the Raft **leader**: it takes every change, writes it to its log, and sends it to the others. A change counts once a majority has stored it.
- **`{"Leader":true,"Reachability":"reachable","Addr":"172.19.0.3:2377"}`**: `.ManagerStatus` in full. **`Addr`** is where the other managers reach this one, port **2377**. Workers have no `ManagerStatus`.
- **`Is Manager: true`**, **`Managers: 3`**, **`Nodes: 3`**: `docker info` on a manager.
- **`Task History Retention Limit: 5`**: old tasks kept per slot (`--task-history-limit`).
- **`Snapshot Interval: 10000`**: after 10,000 log entries, the managers write a snapshot of the whole state and drop the entries before it (`--snapshot-interval`). **`Number of Old Snapshots to Retain: 0`**: only the latest is kept (`--max-snapshots`).
- **`Heartbeat Tick: 1`**, **`Election Tick: 10`**: Raft timing in **ticks**, below.
- **`Heartbeat Period: 5 seconds`**: the nodes' heartbeat to the dispatcher, not Raft's.
- **`Autolock Managers: false`**: whether managers start locked, the next lesson.
- **`Manager Addresses`**: every manager's `Addr`.

Raft's defaults in swarmkit (from the source, `manager/state/raft/raft.go`):

```go
func DefaultNodeConfig() *raft.Config {
	return &raft.Config{
		HeartbeatTick: 1,
		// Recommended value in etcd/raft is 10 x (HeartbeatTick).
		// Lower values were seen to have caused instability because of
		// frequent leader elections when running on flakey networks.
		ElectionTick:    10,
		MaxSizePerMsg:   math.MaxUint16,
		MaxInflightMsgs: 256,
		Logger:          log.L,
		CheckQuorum:     true,
	}
}
```

```go
	if opts.TickInterval == 0 {
		opts.TickInterval = time.Second
	}
```

- **`TickInterval = time.Second`**: one tick is one second.
- **`HeartbeatTick: 1`**: the leader sends the other managers a Raft heartbeat every tick.
- **`CheckQuorum: true`**: a leader that stops hearing from a majority steps down.
- **`ElectionTick: 10`**: a manager that hears nothing from a leader for long enough starts an election. How long is random, so that two managers rarely start at once (from etcd's Raft library, which swarmkit uses, `raft.go`):

```go
func (r *raft) resetRandomizedElectionTimeout() {
	r.randomizedElectionTimeout = r.electionTimeout + globalRand.Intn(r.electionTimeout)
}
```

Between 10 and 19 ticks, so 10 to 19 seconds.

## The leader fails

Stop node1, the leader, and watch from node2:

```console runnable
$ docker service create --detach=false -q --name web --replicas 3 --replicas-max-per-node 1 --publish 8080:80 nginx:alpine >/dev/null; docker service ps -f desired-state=running --format '{{.Name}} {{.Node}}' web; s=$(date +%s); sudo sandbox-dockerd stop; echo "node1's engine stopped after $(($(date +%s)-s)) s"; until ssh -n node2 "docker node ls --format '{{.Hostname}} {{.ManagerStatus}}'" 2>/dev/null | grep -q -e 'node2 Leader' -e 'node3 Leader'; do sleep 0.5; done; echo "a new leader after $(($(date +%s)-s)) s"; ssh -n node2 "docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'"
web.1 node2
web.2 node3
web.3 node1
node1's engine stopped after 2 s
a new leader after 10 s
node1 Unknown Unreachable
node2 Unknown Reachable
node3 Unknown Leader
```

- **`node1's engine stopped after 2 s`**: `web.3` on node1, an nginx, stops quickly.
- **`a new leader after 10 s`**: the shortest election timeout, 10 ticks. Changes waited for those 10 seconds. Nothing was lost: Raft only elects a manager whose log holds every change a majority stored (the Raft paper, section 5.4).
- **`node3 Unknown Leader`**: node3 won. **`node1 Unknown Unreachable`**: Raft cannot reach node1.
- **`Unknown`** for **every** node: a new leader does not trust the statuses its predecessor wrote.

From the dispatcher, which starts on the new leader (swarmkit `manager/dispatcher/dispatcher.go`):

```go
				node.Status.State = api.NodeStatus_UNKNOWN
				node.Status.Message = `Node moved to "unknown" state due to leadership change in cluster`
```

- **`NodeStatus_UNKNOWN`**: until each node sends its next heartbeat, to the new leader this time, which turns it `Ready` again. A node that never does goes `Down` when its grace period runs out.
- **`Node moved to "unknown" state due to leadership change in cluster`**: what `.Status.Message` says meanwhile.

Start node1 again:

```console runnable
$ sudo sandbox-dockerd start >/dev/null; until [ "$(docker node inspect -f '{{.ManagerStatus.Reachability}}' self 2>/dev/null)" = reachable ]; do sleep 1; done; docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'; docker info -f '{{.Swarm.LocalNodeState}} {{.Swarm.ControlAvailable}} {{.Swarm.Managers}}'
node1 Ready Reachable
node2 Ready Reachable
node3 Ready Leader
active true 3
```

- **`node1 Ready Reachable`**: back as an ordinary manager. **`node3 Ready Leader`**: leadership does not move back.
- **`active true 3`**: `docker info`'s `.Swarm.LocalNodeState`, `.Swarm.ControlAvailable` (true on a manager) and `.Swarm.Managers`.

## Quorum

Raft changes anything only when a **majority** of the managers agree. A majority of the managers the swarm has, not of those still alive. From the admin guide:

| Swarm Size | Majority | Fault Tolerance |
| --- | --- | --- |
| 1 | 1 | 0 |
| 2 | 2 | 0 |
| **3** | 2 | **1** |
| 4 | 3 | 1 |
| **5** | 3 | **2** |
| 6 | 4 | 2 |
| **7** | 4 | **3** |
| 8 | 5 | 3 |
| **9** | 5 | **4** |

And the Raft page:

> Raft tolerates up to `(N-1)/2` failures and requires a majority or quorum of `(N/2)+1` members to agree on values proposed to the cluster.

- **An even number adds nothing.** Four managers survive one failure, like three, with one more machine that can fail. From the docs: "An odd number of managers is recommended, because the next even number does not make the quorum easier to keep."
- **Two managers are worse than one.** Either failing leaves one of two, no majority, and there are two machines to fail instead of one.
- **More managers are slower.** Every change waits for a majority to store it. From the docs: "additional manager nodes reduce write performance because more nodes must acknowledge proposals to update the swarm state."
- **Spread them.** The docs suggest at least three availability zones: 1-1-1 for 3 managers, 2-2-1 for 5, 3-2-2 for 7 and 3-3-3 for 9, so that no single zone holds a majority.

```quiz
id: five-managers
question: A swarm has 5 managers. Two of them fail at the same time. What happens?
options:
  - text: The swarm keeps working, because 3 of 5 is a majority
    correct: true
  - text: The swarm stops accepting changes until one comes back
    why: "Five managers tolerate `(5-1)/2 = 2` failures."
  - text: The running tasks stop
    why: "Even a swarm without any quorum keeps its tasks running."
  - text: The remaining 3 managers become a new swarm of 3, with a majority of 2
    why: "The majority is counted from the five the swarm has. Only `--force-new-cluster` or a demotion changes that number."
explain: Five managers survive two failures. A third failure stops all changes, even though two managers would still be running.
```

```quiz
id: four-managers
question: "You have three managers and add a fourth. How many manager failures does the swarm survive now?"
options:
  - text: One, as before
    correct: true
  - text: Two
    why: "Four managers need a majority of 3. Losing two leaves 2 of 4."
  - text: Three, as long as one is left
    why: "One manager of four is no majority."
explain: "The majority of 4 is 3, so the fourth manager adds a machine that can fail without adding a failure the swarm survives. Go from 3 to 5."
```

## Losing the quorum

With three managers, stopping two leaves one, and one of three is not a majority. node3 is the leader now; stop node2 and node3:

```console runnable
$ docker service ps -f desired-state=running --format '{{.Name}} {{.Node}}' web; s=$(date +%s); ssh -n node2 sudo sandbox-dockerd stop; ssh -n node3 sudo sandbox-dockerd stop; echo "node2 and node3 stopped after $(($(date +%s)-s)) s"; until ! docker node ls >/dev/null 2>&1; do sleep 0.5; done; echo "no leader after $(($(date +%s)-s)) s"; docker node ls; docker service scale web=5; docker info -f '{{.Swarm.LocalNodeState}} {{.Swarm.ControlAvailable}} {{.Swarm.Error}}'
web.1 node2
web.2 node3
web.3 node1
node2 and node3 stopped after 5 s
no leader after 25 s
Error response from daemon: rpc error: code = Unknown desc = The swarm does not have a leader. It's possible that too few managers are online. Make sure more than half of the managers are online.
web: Error response from daemon: rpc error: code = Unknown desc = The swarm does not have a leader. It's possible that too few managers are online. Make sure more than half of the managers are online.
active true rpc error: code = Unknown desc = The swarm does not have a leader. It's possible that too few managers are online. Make sure more than half of the managers are online.
```

- **`node2 and node3 stopped after 5 s`**.
- **`no leader after 25 s`**: 20 seconds after the second one stopped, `docker node ls` on node1 fails.
- **`The swarm does not have a leader. It's possible that too few managers are online. Make sure more than half of the managers are online.`**: the error for every management command now.
- **`web: Error response from daemon: …`**: `docker service scale web=5`, the same error, prefixed with the service.
- **`active true rpc error: …`**: node1 still says it is `active` in a swarm and a manager; **`.Swarm.Error`** holds the reason it cannot manage.

Why 20 seconds, and why a second error exists (from the source, swarmkit `raft.go`):

```go
	// lostQuorumTimeout is the number of ticks that can elapse with no
	// leader before LeaderConn starts returning an error right away.
	lostQuorumTimeout = 10
```

```go
func (n *Node) LeaderConn(ctx context.Context) (*grpc.ClientConn, error) {
	cc, err := n.getLeaderConn()
	if err == nil {
		return cc, nil
	}
	if err == raftselector.ErrIsLeader {
		return nil, err
	}
	if n.ticksWithNoLeader.Load() > lostQuorumTimeout {
		return nil, errLostQuorum
	}

	ticker := time.NewTicker(1 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ticker.C:
			cc, err := n.getLeaderConn()
			if err == nil {
				return cc, nil
			}
			if err == raftselector.ErrIsLeader {
				return nil, err
			}
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	}
}
```

- A request that needs the leader goes through **`LeaderConn`**.
- **`n.ticksWithNoLeader.Load() > lostQuorumTimeout`**: after more than 10 ticks without a leader, the `lostQuorumMessage` error comes back at once.
- Before that, the request **waits**, trying every second, until its own deadline: **`ctx.Err()`**, which reaches you as `rpc error: code = DeadlineExceeded desc = context deadline exceeded`, the error the admin guide shows for a lost quorum.
- node1 first had to notice the leader was gone (an election timeout), then count 10 ticks without one.

What still works, and what does not:

```console runnable
$ docker ps --format '{{.Names}} {{.Status}}' | sed 's/\.[a-z0-9]\{25\} / /'; wget -qO- -T 3 http://node1:8080 | grep -o '<title>.*</title>'; docker kill $(docker ps -q -f label=com.docker.swarm.service.name=web) >/dev/null; sleep 20; docker ps -a --format '{{.Names}} {{.Status}}' -f label=com.docker.swarm.service.name=web | sed 's/\.[a-z0-9]\{25\} / /'; wget -qO- -T 3 http://node1:8080 || echo "wget exit $?"
web.3 Up 26 seconds
<title>Welcome to nginx!</title>
web.3 Exited (137) 20 seconds ago
web.3 Exited (0) About a minute ago
wget: can't connect to remote host (172.19.0.3): Connection refused
wget exit 1
```

- **`web.3 Up 26 seconds`**: the task on node1 runs.
- **`<title>Welcome to nginx!</title>`**: the routing mesh still sends it requests.
- **`docker kill`**, then 20 seconds: **`web.3 Exited (137) 20 seconds ago`**, and nothing replaced it. **`web.3 Exited (0) About a minute ago`** is the container from when node1's engine was stopped earlier.
- **`wget: can't connect to remote host (172.19.0.3): Connection refused`**: with no task left on any node, the published port refuses.

From the admin guide:

> Even if a swarm loses the quorum of managers, swarm tasks on existing worker nodes continue to run. However, swarm nodes cannot be added, updated, or removed, and new or existing tasks cannot be started, stopped, moved, or updated.

Bring one manager back:

```console runnable
$ s=$(date +%s); ssh -n node2 sudo sandbox-dockerd start >/dev/null; until docker node ls >/dev/null 2>&1; do sleep 0.5; done; echo "quorum back $(($(date +%s)-s)) s after starting node2"; docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'; sleep 15; docker service ps --format '{{.Name}} {{.Node}} {{.DesiredState}} {{.CurrentState}}' web | head -6
quorum back 20 s after starting node2
node1 Unknown Leader
node2 Ready Reachable
node3 Unknown Unreachable
web.1 node2 Running Running 9 seconds ago
web.1 node2 Shutdown Complete 15 seconds ago
web.2 node3 Running Running about a minute ago
web.3 node1 Running Running 8 seconds ago
web.3 node1 Shutdown Failed 55 seconds ago
web.3 node1 Shutdown Complete about a minute ago
```

- **`quorum back 20 s after starting node2`**: two of three is a majority again. The engine needs a few seconds to start; then the two managers elect a leader.
- **`node1 Unknown Leader`**, **`node2 Ready Reachable`**: node1 won. The new leader marked every node `Unknown`, as above; node2 is already `Ready` again, node1 not yet. **`node3 Unknown Unreachable`**.
- **`web.3 node1 Shutdown Failed 55 seconds ago`**: the killed container, recorded now with the time it failed, and **`web.3 node1 Running Running 8 seconds ago`**, its replacement.
- **`web.1 node2 Shutdown Complete`**: node2's old task, whose container exited when its engine stopped, and a new **`web.1`** on node2.
- **`web.2 node3 Running Running about a minute ago`**: node3 is still stopped. This is the last thing node3 said.

The first choice is always to bring the managers back. Once a majority is online, they elect a leader and carry on.

## A manager cut off

A network failure is not a stopped engine: the manager keeps running, alone. Drop node3's traffic on port 2377 with `iptables` in node3's network namespace, both ways:

```console runnable
$ ssh -n node3 sudo sandbox-dockerd start >/dev/null; for i in $(seq 60); do [ "$(docker node ls -f role=manager --format '{{.ManagerStatus}}' | grep -c Reachable)" = 2 ] && break; sleep 1; done; docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'; ssh -n node3 'sudo iptables -I INPUT -p tcp --dport 2377 -j DROP; sudo iptables -I OUTPUT -p tcp --dport 2377 -j DROP'; s=$(date +%s); until ! ssh -n node3 docker node ls >/dev/null 2>&1; do sleep 0.5; done; echo "node3 alone after $(($(date +%s)-s)) s"; ssh -n node3 docker node ls; docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'; docker service create -d -q --name during busybox sleep infinity >/dev/null && echo 'node1 and node2 created a service'
node1 Ready Leader
node2 Ready Reachable
node3 Ready Reachable
node3 alone after 20 s
Error response from daemon: rpc error: code = DeadlineExceeded desc = context deadline exceeded
node1 Ready Leader
node2 Ready Reachable
node3 Down Unreachable
node1 and node2 created a service
```

- **`node1 Ready Leader`**, **`node2 Ready Reachable`**, **`node3 Ready Reachable`**: node3 started again, and the swarm is whole.
- **`node3 alone after 20 s`**: node3's `docker node ls` fails.
- **`rpc error: code = DeadlineExceeded desc = context deadline exceeded`**: node3's error is the waiting one, from `LeaderConn` above.
- **`node3 Down Unreachable`**: node1's view. node3's heartbeats also go through port 2377, so it is `Down` as a node and `Unreachable` as a manager.
- **`node1 and node2 created a service`**: the other side has two of three, a majority, and works normally.

Remove the rules:

```console runnable
$ ssh -n node3 'sudo iptables -D INPUT -p tcp --dport 2377 -j DROP; sudo iptables -D OUTPUT -p tcp --dport 2377 -j DROP'; s=$(date +%s); until ssh -n node3 docker service ls --format '{{.Name}}' 2>/dev/null | grep -q during; do sleep 0.5; done; echo "node3 caught up after $(($(date +%s)-s)) s"; ssh -n node3 "docker service ls --format '{{.Name}} {{.Replicas}}'"; ssh -n node3 "docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'"; docker service rm during >/dev/null
node3 caught up after 28 s
during 1/1
web 2/3 (max 1 per node)
node1 Unknown Leader
node2 Unknown Reachable
node3 Down Reachable
```

- **`node3 caught up after 28 s`**: node3 reconnected, received the changes it missed, and now lists **`during 1/1`**, the service created while it was cut off. Changes are never made on the side without a majority, so there is nothing to merge.
- **`web 2/3 (max 1 per node)`**: node3's task is no longer counted as running. The managers replaced it while node3 was `Down`, and the replacement waits: node1 and node2 already run one each.
- **`node1 Unknown Leader`**, **`node2 Unknown Reachable`**, **`node3 Down Reachable`**: node3's own list, read right after it caught up, shows statuses that differ from node1's list a moment earlier. The leader's list is the one that counts.

The same heal in a second run, watched from node1 this time, every 2 seconds:

```console runnable
$ docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'; ssh -n node3 'sudo iptables -I INPUT -p tcp --dport 2377 -j DROP; sudo iptables -I OUTPUT -p tcp --dport 2377 -j DROP'; until ! ssh -n node3 docker node ls >/dev/null 2>&1; do sleep 0.5; done; sleep 20; ssh -n node3 'sudo iptables -D INPUT -p tcp --dport 2377 -j DROP; sudo iptables -D OUTPUT -p tcp --dport 2377 -j DROP'; for i in 1 2 3 4 5 6 7 8; do sleep 2; docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}' 2>&1 | tr '\n' ' '; echo; done | uniq; docker node inspect -f '{{.Description.Hostname}}: {{.Status.Message}}' node1 node2
node1 Ready Leader
node2 Ready Reachable
node3 Ready Reachable
node1 Ready Leader node2 Ready Reachable node3 Down Reachable
node1 Ready Leader node2 Ready Reachable node3 Ready Reachable
node1:
node2:
```

- **`node3 Down Reachable`**: Raft reaches node3 again first, so it is `Reachable` as a manager while still `Down` as a node.
- **`node3 Ready Reachable`**: one heartbeat later, `Ready`.
- **`node1: `**, **`node2: `**: empty status messages. node1 stayed the leader, so no node was moved to `Unknown`.

The admin guide's rule for odd numbers comes from this: "Having an odd number of managers ensures that during a network partition, there is a higher chance that the quorum remains available to process requests if the network is partitioned into two sets."

## Two managers, and the demotions the swarm refuses

The swarm refuses a demotion that would leave too few reachable managers. node3 is stopped; then demote:

```console runnable
$ ssh -n node3 sudo sandbox-dockerd stop; until [ "$(docker node inspect -f '{{.ManagerStatus.Reachability}}' node3)" = unreachable ]; do sleep 1; done; docker node demote node2; docker node demote node3; docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'; ssh -n node2 sudo sandbox-dockerd stop; sleep 15; docker node ls
Error response from daemon: rpc error: code = FailedPrecondition desc = can't remove member from the raft: this would result in a loss of quorum
Manager node3 demoted in the swarm.
node1 Ready Leader
node2 Ready Reachable
node3 Down
Error response from daemon: rpc error: code = DeadlineExceeded desc = context deadline exceeded
```

- **`can't remove member from the raft: this would result in a loss of quorum`**: `docker node demote node2`.
- **`Manager node3 demoted in the swarm.`**: demoting the stopped node3 works.
- **`node3 Down`** with no manager status: two managers now, node1 and node2.
- **`rpc error: code = DeadlineExceeded desc = context deadline exceeded`**: node2 stopped, 15 seconds later. Two managers did not survive one failure. node1 had been the leader; with `CheckQuorum`, a leader that loses the majority steps down, and requests then wait for a leader that cannot be elected.

The check (from the source, swarmkit `raft.go`):

```go
func (n *Node) CanRemoveMember(id uint64) bool {
	members := n.cluster.Members()
	nreachable := 0 // reachable managers after removal

	for _, m := range members {
		if m.RaftID == id {
			continue
		}

		// Local node from where the remove is issued
		if m.RaftID == n.Config.ID {
			nreachable++
			continue
		}

		if n.transport.Active(m.RaftID) {
			nreachable++
		}
	}

	nquorum := (len(members)-1)/2 + 1

	return nreachable >= nquorum
}
```

- **`nreachable`**: the managers that would be left, counting the one where the command runs and every other one the transport sees as **`Active`**.
- **`nquorum := (len(members)-1)/2 + 1`**: the majority of the smaller cluster.
- Demoting node2: node1 is left, node3 is not reachable, 1 of the 2 needed. Demoting node3: node1 and node2 are left, 2 of 2.

So with a manager down, demote **that** one, never a healthy one.

## Forcing a new cluster

If the lost managers are gone for good, a surviving manager can start over from its own copy of the state. Three managers again, a secret created, then node2 and node3 stopped:

```console runnable
$ ssh -n node2 sudo sandbox-dockerd start >/dev/null; ssh -n node3 sudo sandbox-dockerd start >/dev/null; until docker node ls >/dev/null 2>&1; do sleep 1; done; docker node promote node3 >/dev/null; for i in $(seq 60); do [ "$(docker node ls -f role=manager --format '{{.ManagerStatus}}' | grep -c Reachable)" = 2 ] && break; sleep 1; done; docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'; docker secret create kept - <<< labpass >/dev/null; for n in node2 node3; do ssh -n $n sudo sandbox-dockerd stop; done; until ! docker node ls >/dev/null 2>&1; do sleep 1; done; docker node ls
node1 Ready Leader
node2 Ready Reachable
node3 Ready Reachable
Error response from daemon: rpc error: code = Unknown desc = The swarm does not have a leader. It's possible that too few managers are online. Make sure more than half of the managers are online.
```

- **`node1 Ready Leader`**, two **`Reachable`**: node3 promoted again.
- **`The swarm does not have a leader.`**: the quorum is gone.

Now force a new cluster on node1:

```console runnable
$ s=$(date +%s); docker swarm init --force-new-cluster; echo "took $(($(date +%s)-s)) s"; docker node ls --format '{{.Hostname}} {{.Status}} {{.Availability}} {{.ManagerStatus}}'; docker info -f 'managers={{.Swarm.Managers}} nodes={{.Swarm.Nodes}}'; docker service ls --format '{{.Name}} {{.Replicas}}'; docker secret ls --format '{{.Name}}'
Swarm initialized: current node (gjfw75024ko5rx5c1huhjab27) is now a manager.

To add a worker to this swarm, run the following command:

    docker swarm join --token SWMTKN-1-1b39v2…-53zm… 172.19.0.3:2377

To add a manager to this swarm, run 'docker swarm join-token manager' and follow the instructions.
took 16 s
node1 Ready Active Leader
node2 Unknown Active
node3 Unknown Active
managers=1 nodes=3
web 2/3 (max 1 per node)
kept
```

- **`Swarm initialized: current node (gjfw…) is now a manager.`**: the same message as a first `docker swarm init`, but node1 keeps its node ID, the one it had in the first listing. The join command for workers follows, as after any `init`.
- **`took 16 s`**.
- **`node1 Ready Active Leader`**, **`node2 Unknown Active`**, **`node3 Unknown Active`**: node2 and node3 are still in the node list, with no manager status. **`managers=1 nodes=3`**: one manager, the only member of the new Raft cluster.
- **`web 2/3 (max 1 per node)`**: the service is still there. Two tasks are still recorded as running, node1's and one on a stopped node: the count is of tasks whose last recorded state is `Running`, wherever they are (from the source, swarmkit `manager/controlapi/service.go`):

```go
				if task.Status.State == api.TaskStateRunning {
					status.RunningTasks++
				}
```

- **`kept`**: the secret too. Services, networks, secrets, configs and nodes all come from node1's copy.

From the docs:

> When you run the `docker swarm init` command with the `--force-new-cluster` flag, the Docker Engine where you run the command becomes the manager node of a single-node swarm which is capable of managing and running services. The manager has all the previous information about services and tasks, worker nodes are still part of the swarm, and services are still running.

Start node2 and node3:

```console runnable
$ s=$(date +%s); for n in node2 node3; do ssh -n $n sudo sandbox-dockerd start >/dev/null; done; for i in $(seq 90); do [ "$(docker node ls -f role=manager --format '{{.ManagerStatus}}' | grep -c Reachable)" = 2 ] && break; sleep 1; done; echo "after $(($(date +%s)-s)) s:"; docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'; sleep 10; docker service ls --format '{{.Name}} {{.Replicas}}'
after 67 s:
node1 Ready Leader
node2 Ready Reachable
node3 Ready Reachable
web 3/3 (max 1 per node)
```

- **`after 67 s:`** **`node2 Ready Reachable`**, **`node3 Ready Reachable`**: both came back as **managers** on their own, without `docker node promote`, in about a minute.
- **`web 3/3`**: the service is whole again.

Managers that never come back stay in the list: demote them, then `docker node rm --force`, and promote others until there are three or five again.

Use it only when the majority is really gone. The new cluster starts from this manager's copy of the state: changes it had not received yet are lost, and managers that were only cut off fall in line with it when they return.

```quiz
id: which-error
question: "`docker node ls` on a manager answers `rpc error: code = DeadlineExceeded desc = context deadline exceeded`. A minute later it answers `The swarm does not have a leader.` at once. What happened in between?"
options:
  - text: Nothing changed; the manager first waited for a leader, and after 10 ticks without one it stopped waiting
    correct: true
  - text: The swarm lost a second manager
    why: "Both errors come from `LeaderConn`; which one you get depends on how long there has been no leader."
  - text: The manager was demoted
    why: "A worker answers `This node is not a swarm manager. Worker nodes can't be used to view or modify cluster state.` and more."
  - text: The swarm recovered and lost the quorum again
    why: "Nothing suggests that. The two errors are the same problem, before and after `lostQuorumTimeout`."
explain: "`LeaderConn` waits for a leader until the request's deadline while fewer than 10 ticks have passed without one, and fails at once after that."
```

```mistakes
- **Two managers.** They survive no failure at all: either one failing leaves one of two, and that is no majority. One manager is as safe, and three are safer.
- **An even number of managers.** Four survive one failure, like three; six survive two, like five.
- **Demoting a healthy manager while another is down.** The swarm refuses it, and rightly. Demote the one that is down.
- **Forcing a new cluster during a blip.** Managers that are only slow or cut off come back on their own, with nothing lost. Forcing a new cluster first can throw away changes the surviving manager had not received.
- **Restarting every manager at once** for an upgrade. Restart one, wait until it is `Reachable` again, then the next.
- **Trusting `docker service ls` while a node is down.** It counts tasks whose last recorded state is `Running`, including those on nodes nobody can reach. `docker service ps` shows what the managers want and what they last heard.
- **Reading `context deadline exceeded` as a network problem.** On a manager it usually means the swarm has no leader yet.
- **Copying a manager's `raft` directory to another node.** From the admin guide: "You should never restart a manager node by copying the `raft` directory from another node." Demote, remove and join it again instead.
```

## Practice

```task
id: worker-fails
title: A worker fails
goal: |
  A service **web** runs three tasks, one per node. Stop Docker on **node3**, then watch the managers mark it `Down` and run all three tasks on node1 and node2. Leave node3 stopped.
hints:
  - "`ssh node3 sudo sandbox-dockerd stop`"
  - "`docker node ls` and `docker service ps web` show the swarm catching up. It takes about 20 seconds."
setup: |
  @include shared/cluster.sh
  # node2 and node3 as workers, and web spread over all three nodes
  docker node demote node2 node3 >/dev/null 2>&1
  @include shared/web.sh
checks:
  - name: node3 is Down
    run: docker node inspect -f '{{.Status.State}}' node3
    expect: down
    within: 40
  - name: Three tasks of web run on node1 and node2
    run: docker service ps web -f desired-state=running --format '{{.Node}} {{.CurrentState}}' | grep -v '^node3' | grep -c Running
    expect: "3"
    within: 40
  - name: node1 and node2 still serve on port 8080
    run: for n in node1 node2; do wget -qO- -T 3 http://$n:8080; done | grep -c '<h1>Welcome to nginx'
    expect: "2"
    within: 20
solution: |
  ssh node3 sudo sandbox-dockerd stop
  docker node ls
  docker service ps web
```

```task
id: new-leader
title: The leader fails
goal: |
  The swarm has three managers, and node1 leads. Stop Docker on **node1** itself, then check from **node2** that the other two managers elected a new leader. Leave node1 stopped.
hints:
  - "`sudo sandbox-dockerd stop` stops this node's engine. Docker commands on node1 fail from then on: use `ssh node2 docker node ls`."
  - "The election takes 10 to 19 seconds."
setup: |
  @include shared/cluster.sh
  @include shared/web.sh
  @include shared/three-managers.sh
checks:
  - name: Docker is stopped on node1
    run: docker info >/dev/null 2>&1 && echo running || echo stopped
    expect: stopped
  - name: node2 or node3 leads now
    run: ssh -n node2 "docker node ls -f role=manager --format '{{.Hostname}} {{.ManagerStatus}}'" | grep Leader | cut -d' ' -f1
    match: 'node[23]'
    within: 40
solution: |
  sudo sandbox-dockerd stop
  ssh node2 docker node ls
```

```task
id: lose-quorum
title: Lose the quorum
goal: |
  The swarm has three managers. Stop Docker on **node2** and **node3**, then try `docker node ls` on node1. It has no majority left, so it cannot answer, but web keeps serving.
hints:
  - "`ssh node2 sudo sandbox-dockerd stop`, then the same for node3."
  - "The first errors say `context deadline exceeded`; after about 20 seconds, `The swarm does not have a leader`."
setup: |
  @include shared/cluster.sh
  @include shared/web.sh
  @include shared/three-managers.sh
checks:
  - name: Docker is stopped on node2 and node3
    run: for n in node2 node3; do ssh -n $n docker info >/dev/null 2>&1 && echo running || echo stopped; done | tr '\n' ' '
    expect: stopped stopped
  - name: node1 says the swarm has no leader
    run: docker node ls 2>&1 >/dev/null | grep -o 'does not have a leader'
    expect: does not have a leader
    within: 60
  - name: node1 still serves web on port 8080
    run: wget -qO- -T 2 http://node1:8080 | grep -c '<h1>Welcome to nginx'
    expect: "1"
    within: 20
solution: |
  ssh node2 sudo sandbox-dockerd stop
  ssh node3 sudo sandbox-dockerd stop
  docker node ls
```

```task
id: force-new-cluster
title: Recover with a new cluster
goal: |
  Make node1 a working manager again with `docker swarm init --force-new-cluster`. Then start Docker on **node2** and **node3**, and wait until they are back as reachable managers and web runs 3 of 3.
hints:
  - "`ssh node2 sudo sandbox-dockerd start`"
  - The returning managers take about a minute to show `Reachable`.
setup: |
  # start from where the last task ended: three managers, two of them stopped
  if docker node ls >/dev/null 2>&1; then
    @include shared/cluster.sh
    @include shared/web.sh
    @include shared/three-managers.sh
    for n in node2 node3; do ssh -n $n sudo sandbox-dockerd stop; done
    for i in $(seq 40); do docker node ls >/dev/null 2>&1 || break; sleep 1; done
  fi
checks:
  - name: node1 is the leader again
    run: docker node inspect -f '{{.ManagerStatus.Leader}}' node1
    expect: "true"
  - name: node2 and node3 are back as reachable managers
    run: docker node ls -f role=manager --format '{{.ManagerStatus}}' | sort | tr '\n' ' '
    expect: Leader Reachable Reachable
    within: 120
  - name: web runs 3 of 3
    run: docker service ls --filter name=web --format '{{.Replicas}}'
    expect: 3/3
    within: 60
solution: |
  docker swarm init --force-new-cluster
  ssh node2 sudo sandbox-dockerd start
  ssh node3 sudo sandbox-dockerd start
  docker node ls
```
