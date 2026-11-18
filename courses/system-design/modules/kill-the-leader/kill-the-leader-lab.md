---
id: kill-the-leader-lab
title: "Kill the leader"
summary: "A leader's death is the event Raft was designed to survive, so this is the lesson that earns the module its name. You read the current term and the current leader, kill the leader's container outright, and watch the two survivors notice the silence, time out, and run an election that produces a new leader for a strictly higher term. The term climbing by at least one is the fingerprint of a real election, and the cluster serving a write again is proof the new leader is doing the job. You capture the term before and after and the fact that a survivor now leads, and assert those invariants rather than racing the election live."
minutes: 32
objectives:
  - "Read the leader and the term, then kill the leader's container and observe the cluster detect the loss"
  - "Show that the survivors elect a new leader for a strictly higher term, and that the new leader is one of them"
  - "Confirm the cluster serves a write again once the new leader is in place"
  - "Capture the term change and the new leadership as evidence and assert the invariants instead of grading a live election"
sources:
  - title: "In Search of an Understandable Consensus Algorithm (Extended Version) -- Ongaro & Ousterhout"
    url: https://raft.github.io/raft.pdf
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
resources:
  - title: "etcd documentation"
    url: https://etcd.io/docs/
    kind: docs
    note: "endpoint status reports the raft term that climbs at each election, and endpoint health tells you when the cluster can serve again."
---

The reason Raft exists is this moment: the leader -- the one node every write flows through -- is
gone, and the system has to keep working without anyone telling it what happened. On a single machine
there is no equivalent; the process that owned the data is the process that died, and the data is
simply unavailable until something restarts it. A Raft cluster treats the leader's death as a routine
event. The followers were already watching for it, and when it comes they promote one of themselves
and carry on. This lesson makes that happen on purpose and reads the trace it leaves behind.

The trace is the **term**. A term is Raft's logical clock for leadership: each successful election
increments it, and a node will only accept a leader whose term is at least as high as its own. So the
single most reliable sign that an election really happened -- as opposed to the old leader just pausing
and coming back -- is that the term after is strictly greater than the term before. If you remember
one thing from this lesson, remember that the term is how you tell a genuine failover from a hiccup.

```mermaid
stateDiagram-v2
  [*] --> Follower
  Follower --> Candidate: election timeout\n(no heartbeat from leader)
  Candidate --> Candidate: split vote\n(start a new term, try again)
  Candidate --> Leader: won a majority of votes
  Leader --> Follower: discovers a higher term
  Candidate --> Follower: another node won this term
  Leader --> [*]: process killed
```

When you kill the leader, every follower stops receiving its heartbeats. After a randomized election
timeout one of them gives up waiting, increments its term, becomes a candidate, and asks the others to
vote for it. With the old leader gone and two nodes left, a majority is still two, so the first
candidate to ask gets the second node's vote and wins. The randomized timeout is what keeps the two
survivors from both becoming candidates at the same instant and splitting the vote forever -- the same
mechanism you built with a jittered election timer in Rust.

## Read the starting state

Bring the cluster up (the setup does this for the task; here do it once by hand with the image from
the previous lesson) and read the leader and term before you touch anything:

```console runnable
$ docker exec n1 etcdctl endpoint status --cluster -w table
Error response from daemon: No such container: n1
```

Note the single `IS LEADER` row and the `RAFT TERM` every node shares. That term is your baseline.

## Kill the leader

Find the leader and kill its container. `docker kill` sends SIGKILL -- no clean shutdown, no goodbye
message to the peers, which is exactly the abrupt loss Raft must handle. Here the leader happens to be
found and removed in one step:

```console runnable
$ L=$(for n in n1 n2 n3; do s=$(docker exec "$n" etcdctl -w json endpoint status 2>/dev/null); lid=$(echo "$s" | grep -oE '"leader":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); mid=$(echo "$s" | grep -oE '"member_id":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); [ -n "$lid" ] && [ "$lid" = "$mid" ] && echo "$n"; done)
$ docker kill "$L"
invalid container name or ID: value is empty
```

## Wait for the new leader, then read the term

The survivors need a moment to notice the silence and run the election. Do not sleep a fixed amount
and hope -- **wait for** the cluster to serve again, which only succeeds once a new leader exists and
can commit. Ask a survivor to accept a write, and poll until it does:

```console runnable
$ S=$(for n in n1 n2 n3; do [ "$n" != "$L" ] && docker exec "$n" true 2>/dev/null && echo "$n" && break; done)
$ wait-for --timeout 60 -- docker exec "$S" etcdctl --command-timeout=3s put probe up
wait-for: timed out after 60s waiting for: docker exec  etcdctl --command-timeout=3s put probe up
--- last attempt ---
Error response from daemon: No such container: etcdctl
```

Now read the leader and term again from a survivor:

```console runnable
$ docker exec "$S" etcdctl endpoint status --cluster -w table
invalid container name or ID: value is empty
```

Two things changed and one did not. The `RAFT TERM` is higher than your baseline -- at least one
election ran. The `IS LEADER` row is now on one of the two survivors, never the node you killed. And
the cluster is serving again: the `put probe up` above went through, which it could not have done
without a leader to commit it. The dead node is still dead; the cluster simply stopped needing it.

```console runnable
$ docker rm -f n1 n2 n3
$ docker network rm raftnet
Error response from daemon: network raftnet not found
exit status 1
```

## Why the term is the thing to watch

It is tempting to detect the failover by watching for the leader's name to change, and in a
controlled experiment that works. But in a real system the old leader can come back -- maybe it was a
long garbage-collection pause, not a crash -- and if it comes back in the *same* term before anyone
elected a replacement, nothing really failed over. The term distinguishes these. A strictly higher
term means a node won a fresh election, which means a majority agreed to a new leadership, which is the
only thing that actually protects your committed data. Name changes are cosmetic; term changes are the
guarantee. This is why the task below captures the term before and after and asserts that it climbed,
rather than asserting that some particular node is now in charge.

## Assert on the capture, not on the race

Whether the election has finished at the exact instant a check looks is timing-dependent, so grading
the live cluster would pass or fail on luck. You capture the durable facts -- the term before the
kill, the term after the new leader is serving, and that the new leader is a survivor -- and assert
invariants over them. The record does not move even though the election that produced it was over in a
second.

```task
id: xktl-failover
title: "Kill the leader and prove the failover"
goal: |
  The setup has built a healthy three-node Raft cluster -- `n1`, `n2`, `n3` on `raftnet`, each with
  `--cap-add NET_ADMIN` -- and it has already elected a leader.

  Kill the leader and prove the cluster failed over correctly.

  1. Before killing anything, read the current raft term from any node and capture it as event
     `before` with field `term=<number>`.
  2. Find the leader and kill its container with `docker kill`.
  3. Wait until a surviving node can serve a write again -- that only works once a new leader exists.
  4. Read the raft term from a survivor. Capture event `after` with `term=<number>`, and separately
     capture `elected` with `bumped=1` if the new term is strictly greater than the term you recorded
     before (and `bumped=0` if it is not).
  5. Capture `newleader` with `survivor=1` if the node now reporting itself leader is one of the two
     survivors (and `survivor=0` if, impossibly, it is the killed node).

  The election is transient, so capture the facts and let the checks assert the invariants.
hints:
  - "A node is the leader when its own status's leader id equals its own member id: `docker exec <node> etcdctl -w json endpoint status` prints both."
  - "Read the term with `docker exec <node> etcdctl -w json endpoint status | grep -oE '\"raft_?[Tt]erm\":\"?[0-9]+' | head -1 | grep -oE '[0-9]+'`."
  - "After the kill, `wait-for --timeout 60 -- docker exec <survivor> etcdctl --command-timeout=3s put probe up` blocks until a new leader can commit."
  - "Compute bumped with shell arithmetic: `[ \"$after\" -gt \"$before\" ] && cap elected bumped=1 || cap elected bumped=0`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f n1 n2 n3 >/dev/null 2>&1 || true
  docker network rm raftnet >/dev/null 2>&1 || true
  if ! docker image inspect etcd-node >/dev/null 2>&1; then
    docker build -t etcd-node - <<'DOCKER'
  FROM debian:bookworm-slim
  RUN apt-get update && apt-get install -y --no-install-recommends iproute2 iptables ca-certificates && rm -rf /var/lib/apt/lists/*
  COPY --from=quay.io/coreos/etcd:v3.5.17 /usr/local/bin/etcd /usr/local/bin/etcdctl /usr/local/bin/
  DOCKER
  fi
  docker network create raftnet >/dev/null
  for N in n1 n2 n3; do
    docker run -d --name "$N" --network raftnet --cap-add NET_ADMIN etcd-node \
      etcd --name "$N" --data-dir /data \
        --listen-client-urls http://0.0.0.0:2379 --advertise-client-urls "http://$N:2379" \
        --listen-peer-urls http://0.0.0.0:2380 --initial-advertise-peer-urls "http://$N:2380" \
        --initial-cluster n1=http://n1:2380,n2=http://n2:2380,n3=http://n3:2380 \
        --initial-cluster-state new --initial-cluster-token raft >/dev/null
  done
  wait-for --timeout 90 -- docker exec n1 etcdctl endpoint health
checks:
  - name: "a term was recorded before the kill"
    run: assert-evidence before >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the election bumped the term"
    run: assert-evidence elected --where bumped=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the new leader is one of the survivors"
    run: assert-evidence newleader --where survivor=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the cluster serves a write again after the failover"
    run: S=$(for n in n1 n2 n3; do docker exec "$n" etcdctl --command-timeout=3s endpoint health >/dev/null 2>&1 && { echo "$n"; break; }; done); docker exec "$S" etcdctl --command-timeout=5s put done yes >/dev/null 2>&1 && docker exec "$S" etcdctl --command-timeout=5s get done --print-value-only
    expect: yes
    within: 40
solution: |
  term_of() { docker exec "$1" etcdctl --command-timeout=3s -w json endpoint status 2>/dev/null | grep -oE '"raft_?[Tt]erm":"?[0-9]+' | head -1 | grep -oE '[0-9]+'; }
  leader_among() { for n in "$@"; do s=$(docker exec "$n" etcdctl --command-timeout=3s -w json endpoint status 2>/dev/null) || continue; lid=$(echo "$s" | grep -oE '"leader":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); mid=$(echo "$s" | grep -oE '"member_id":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); [ -n "$lid" ] && [ "$lid" = "$mid" ] && { echo "$n"; return 0; }; done; return 1; }
  before=$(term_of n1)
  cap before term="$before"
  L=$(leader_among n1 n2 n3)
  docker kill "$L" >/dev/null
  S=""
  for n in n1 n2 n3; do [ "$n" != "$L" ] && { S="$n"; break; }; done
  wait-for --timeout 60 -- docker exec "$S" etcdctl --command-timeout=3s put probe up
  survivors=$(for n in n1 n2 n3; do [ "$n" != "$L" ] && printf '%s ' "$n"; done)
  after=$(term_of "$S")
  cap after term="$after"
  [ -n "$after" ] && [ -n "$before" ] && [ "$after" -gt "$before" ] && cap elected bumped=1 || cap elected bumped=0
  NL=$(leader_among $survivors)
  case " $survivors " in *" $NL "*) cap newleader survivor=1 ;; *) cap newleader survivor=0 ;; esac
```

The leader died and the cluster did not. Two nodes noticed the missing heartbeats, one of them won a
fresh election for a higher term, and writes resumed -- all without a client doing anything but
retrying. What you have not yet tested is the nastier version of leader loss, where the leader is not
dead but merely cut off: still running, still thinking it is in charge, but unable to reach a majority.
That is the next lesson, and it is where partial failure and consensus meet.

```quiz
id: ktl-term-bump
question: "After you kill the leader and a new one takes over, the raft term is strictly higher than before. Why is that the right thing to assert?"
options:
  - text: "A strictly higher term means a node won a fresh election with a majority's votes, which is the only event that actually fails leadership over; a same-term return would just be the old leader pausing and resuming"
    correct: true
  - text: "The term is a timestamp, so a higher term just means time passed during the kill"
    correct: false
  - text: "The term counts the number of keys written, so it rises because of the probe write"
    correct: false
  - text: "A higher term proves the killed node came back, since only it can raise the term"
    correct: false
explain: "A term is Raft's logical clock for leadership: it increments only when a candidate starts an election, and a candidate wins only with a majority of votes. So a strictly higher term is proof that a real election happened and a majority agreed on new leadership -- the event that protects committed data. It is not a wall-clock timestamp and has nothing to do with how many keys were written. A leader that merely paused and resumed in the same term never failed over, which is exactly the case the term lets you rule out."
```

```quiz
id: ktl-why-wait
question: "Right after docker kill of the leader, why wait-for a survivor to accept a write instead of sleeping a fixed two seconds and then checking?"
options:
  - text: "The election takes a variable, randomized amount of time; wait-for polls until the cluster can actually commit, so it is neither too early (flaky failure) nor needlessly slow"
    correct: true
  - text: "Sleeping is not allowed in the sandbox at all"
    correct: false
  - text: "wait-for restarts the killed leader, which the check needs"
    correct: false
  - text: "A fixed sleep would heal the cluster too fast and skip the election"
    correct: false
explain: "Election timeouts are randomized precisely so the survivors do not all become candidates at once, which means the time from the kill to a working new leader varies from run to run. A fixed sleep is a bet on that timing: too short and the check races the election and fails intermittently; too long and every run pays the worst case. wait-for polls a real readiness signal -- a survivor accepting a write, which requires a committed leader -- and returns as soon as it is true, giving up loudly only if it never becomes true."
```

```quiz
id: ktl-new-leader-survivor
question: "Why does the task assert that the new leader is one of the two survivors rather than asserting it is, say, n2 specifically?"
options:
  - text: "Which survivor wins the election is a timer race that differs between runs; the invariant that always holds is that the new leader is one of the nodes still alive, never the one you killed"
    correct: true
  - text: "n2 can never be the leader because it was listed second"
    correct: false
  - text: "etcd always promotes the lowest-numbered surviving node, so naming it is safe"
    correct: false
  - text: "The killed node is actually eligible to lead again immediately, so no node can be ruled out"
    correct: false
explain: "After the kill there are two candidates for leadership and which one wins depends on whose randomized election timer fires first -- an accident of the run. Asserting a specific survivor would be grading a value, not an invariant, and would flake. The guarantee that holds every time is that the new leader is a live node: the killed node cannot lead because it is not running and cannot receive votes. So the stable check is survivor membership, not identity."
```
