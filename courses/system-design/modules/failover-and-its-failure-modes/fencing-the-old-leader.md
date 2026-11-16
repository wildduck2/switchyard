---
id: fencing-the-old-leader
title: "Fencing the old leader"
summary: "The split brain of the previous lesson happened because a returning old leader could still write. Fencing is the defence: when a follower is promoted, the old leader's later writes are refused, so even if it comes back believing it still leads, it cannot corrupt anything. The robust mechanism is a fencing token -- a number that increases on every leadership change, carried on every write, and checked at the resource that stores the data, which remembers the highest token it has seen and rejects any lower one. This lesson builds a tiny storage resource with and without that check, replays the classic paused-leader attack against both, and watches the fenced store refuse the stale write while the unfenced one is silently corrupted."
minutes: 30
objectives:
  - "Explain why a lock or lease alone does not stop a paused leaseholder from writing after its lease expired"
  - "Define a fencing token and state the one rule that makes it work: the resource rejects any token lower than the highest it has seen"
  - "Build a storage resource that enforces a fencing token and show it refusing a returning old leader's stale write"
  - "Contrast fencing with STONITH, and name how PostgreSQL timelines and pg_rewind realise the same idea"
  - "Capture the refusal as evidence and assert the invariant on the capture"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems: fencing tokens"
    url: https://dataintensive.net/
  - title: "Martin Kleppmann -- How to do distributed locking (fencing tokens)"
    url: https://martin.kleppmann.com/2016/02/08/how-to-do-distributed-locking.html
resources:
  - title: "PostgreSQL -- pg_rewind (demoting a diverged old primary to a standby)"
    url: https://www.postgresql.org/docs/18/app-pgrewind.html
    kind: docs
  - title: "PostgreSQL -- Continuous archiving and timelines"
    url: https://www.postgresql.org/docs/18/continuous-archiving.html
    kind: docs
---

Split brain needed two things to be true at once: a follower was promoted, and the old leader could
still write. The previous lesson supplied both. **Fencing** removes the second. The idea is to make the
old leader's late writes *refused* -- not politely declined by the old leader itself, which cannot be
trusted to know it is stale, but rejected by whatever actually stores the data. If the old leader comes
back from the dead and tries to write, the write bounces, and there is nothing to reconcile.

The reason this needs care is the same process pause from Part 7. Picture the usual coordination
setup: a node is the leader only while it holds a **lease** from a lock service like ZooKeeper or etcd.
The lease is time-bounded, so if the leader dies the lease expires and someone else can take it. That
sounds airtight until you remember that a node can pause -- a long garbage collection, a hypervisor
descheduling the VM -- for longer than the lease. During the pause the lease expires, a new leader
takes a fresh lease, and then the old leader *wakes up still believing its lease is valid*, because
from inside the pause no time passed. It was holding a lock; it has no idea the lock is now someone
else's. So it writes.

```mermaid
sequenceDiagram
  participant O as old leader
  participant Lk as lock service
  participant N as new leader
  participant S as storage
  O->>Lk: acquire lease
  Lk-->>O: granted
  Note over O: long GC pause (lease expires meanwhile)
  Lk-->>N: grants the lease to new leader
  N->>S: write (it is the leader now)
  Note over O: wakes, still believes it holds the lease
  O->>S: write (stale!)
  Note over S: without fencing, this stale write lands
```

A lease does not save you here, because the thing that enforces the lease (the lock service) is not the
thing that receives the write (the storage). The old leader never asks the lock service again before
writing -- why would it, it thinks it holds the lease -- so the lock service's knowledge that the lease
moved is never consulted at the moment that matters.

## The fencing token

The fix is to carry the lock service's knowledge *onto the write itself*, as a number, and check it at
the storage. Every time the lock service grants leadership it also hands out a **fencing token**: an
integer that only ever increases. The first leader gets 33, the next gets 34, the next 35; the token
is monotonic across leadership changes, so a later leader always has a strictly larger token than any
earlier one. Every write a leader sends to storage carries its token. And the storage enforces one
rule, the whole trick in a sentence:

> The storage remembers the highest token it has ever accepted and refuses any write whose token is
> lower.

Now replay the attack. The old leader held token 33. While it was paused, the new leader took token 34
and wrote -- so the storage has now seen 34. The old leader wakes and writes with its token 33. The
storage compares: 33 is lower than 34, so the write is refused. The old leader is **fenced**. It did
not have to cooperate, it did not have to know it was stale, and the storage did not have to be able to
reach it or kill it -- the number on the write was enough.

```mermaid
flowchart TB
  W["write arrives with token t"] --> C{t >= highest<br/>token seen?}
  C -->|yes| A[accept, set highest = t]
  C -->|no| R[refuse: a newer leader<br/>has already written]
```

The load-bearing detail is *where* the check lives. It has to be at the storage -- the final authority
on what is written -- not at the lock service and not in the leader's own code. The leader's own code
cannot be trusted, because a paused leader runs stale code with stale beliefs. The lock service knows
the truth but is not in the write path. Only the resource that actually persists the data is in a
position to say no at the moment of the write, so that is where the token is enforced.

## Build the resource, twice

Make a tiny storage resource you can attack. It is a script that holds one value and, in the fenced
version, one remembered token. First the **unfenced** version -- it takes a token but ignores it,
which is how most storage behaves by default:

```sh runnable
mkdir -p ~/lab/fencing
rm -rf ~/lab/fencing/data ~/lab/fencing/data-naive
cat > ~/lab/fencing/store-naive <<'EOF'
#!/bin/sh
set -u
d=${STORE_DIR:-$HOME/lab/fencing/data-naive}
mkdir -p "$d"
v="$d/value"
case "${1:-}" in
  write) t=$2; val=$3; printf '%s\n' "$val" > "$v"; echo "OK (unfenced) token=$t value=$val" ;;
  read)  cat "$v" 2>/dev/null ;;
  *)     echo "usage: store-naive write <token> <value> | read" >&2; exit 2 ;;
esac
EOF
chmod +x ~/lab/fencing/store-naive
```

Now the **fenced** version. The only difference is the three lines that remember the highest token and
refuse anything lower:

```sh runnable
cat > ~/lab/fencing/store <<'EOF'
#!/bin/sh
set -u
d=${STORE_DIR:-$HOME/lab/fencing/data}
mkdir -p "$d"
seen="$d/seen"; v="$d/value"
[ -f "$seen" ] || echo 0 > "$seen"
case "${1:-}" in
  write)
    t=$2; val=$3; cur=$(cat "$seen")
    if [ "$t" -lt "$cur" ]; then echo "REFUSED token=$t (storage has seen $cur)"; exit 1; fi
    echo "$t" > "$seen"; printf '%s\n' "$val" > "$v"
    echo "OK token=$t value=$val" ;;
  read)  cat "$v" 2>/dev/null ;;
  *)     echo "usage: store write <token> <value> | read" >&2; exit 2 ;;
esac
EOF
chmod +x ~/lab/fencing/store
```

## The attack on the unfenced store

Replay the paused-leader sequence. The old leader (token 33) writes, the new leader (token 34) writes,
and then the old leader wakes and writes again with its stale token 33:

```console runnable
$ ~/lab/fencing/store-naive write 33 old-leader
OK (unfenced) token=33 value=old-leader
$ ~/lab/fencing/store-naive write 34 new-leader
OK (unfenced) token=34 value=new-leader
$ ~/lab/fencing/store-naive write 33 stale-old-leader
OK (unfenced) token=33 value=stale-old-leader
$ ~/lab/fencing/store-naive read
stale-old-leader
```

The final read returns `stale-old-leader`. The old leader's late write clobbered the new leader's,
because the unfenced store had no way to know 33 was stale -- it took every write in arrival order. That
is the storage-layer face of split brain: the returning old leader overwrites the truth.

## The attack on the fenced store

Same sequence, fenced store:

```console runnable
$ ~/lab/fencing/store write 33 old-leader
OK token=33 value=old-leader
$ ~/lab/fencing/store write 34 new-leader
OK token=34 value=new-leader
$ ~/lab/fencing/store write 33 stale-old-leader; echo "exit=$?"
REFUSED token=33 (storage has seen 34)
exit=1
$ ~/lab/fencing/store read
new-leader
```

The third write prints `REFUSED token=33 (storage has seen 34)` and exits non-zero, and the final read
returns `new-leader`. The old leader was fenced at the only place it could be -- the storage -- using
nothing but the number on its write. Capture the refusal as evidence and assert on it:

```console runnable
$ ~/lab/fencing/store write 33 stale-again >/dev/null 2>&1 && cap fenced refused=0 || cap fenced refused=1
$ assert-evidence fenced --where refused=1 >/dev/null && echo CONFIRMED
CONFIRMED
```

## STONITH, and the real systems

The blunt alternative to fencing is **STONITH** -- "shoot the other node in the head": the moment you
promote a follower, you forcibly kill the old leader (cut its power, revoke its network, stop its VM) so
it can never write again. STONITH works, and managed clusters use it, but it has a weakness that
fencing does not: it needs you to *reach* the old leader to kill it, and the whole reason you are
failing over may be that you cannot reach it. If the old leader is on the far side of a partition, your
kill command cannot get to it either, and it keeps writing on its side. A fencing token needs no
reachability to the old leader at all -- the refusal happens at the storage, on the next write, whether
or not anyone can find the old leader. In practice, robust systems do both: STONITH when they can, and
fence so that a missed kill is still harmless.

Real systems supply the monotonic token for you. ZooKeeper's `zxid` and the `cversion` of a znode
increase on every change; etcd hands back a `mod_revision` that only grows; both are used exactly as
fencing tokens. PostgreSQL has its own version of the same idea: when a standby is promoted it starts a
new **timeline**, and the timeline ID increments. An old primary that returns is on the previous
timeline, and a correctly configured system -- a shared WAL archive, or followers told to require the
new timeline -- will refuse to accept or follow its stream, because the timeline ID is lower. Bringing
the old primary back as a healthy follower then requires `pg_rewind`, which rewinds it to the point
where the timelines diverged and lets it follow the new leader forward. The timeline is the fencing
token; `pg_rewind` is the controlled way to accept a fenced node back.

```console runnable
$ rm -rf ~/lab/fencing
```

So fencing closes the loop this module opened. Failover must guess whether the leader is dead
(lesson 1's detection), and a wrong guess makes two leaders (lesson 2's split brain). Fencing makes the
wrong guess survivable: the old leader can believe whatever it likes, but a monotonic token checked at
the storage means only the current leader's writes land. It is the difference between a failover that
risks corruption and one that is merely, at worst, briefly read-only.

```quiz
id: fn-lease-alone
question: "A leader holds a time-bounded lease from a lock service. Why does the lease alone not stop it from writing stale data after a long GC pause?"
options:
  - text: "The leader can pause past the lease's expiry and wake still believing it holds the lease, and it does not re-check the lock service before writing -- so the lock service's knowledge that the lease moved is never consulted at the write"
    correct: true
  - text: "Leases are advisory in every lock service, so no node is ever actually bound by one"
    correct: false
  - text: "The lease expires on the storage, not on the leader, so the storage keeps honouring it"
    correct: false
  - text: "A GC pause cancels the lease immediately, so the leader never had one to begin with"
    correct: false
explain: "From inside a pause, no time passes for the paused process: it wakes with the same beliefs it had before, including that its lease is valid. Meanwhile the lease really did expire and a new leader took a fresh one. The lock service knows this, but the old leader does not ask it again before writing, so that knowledge never reaches the write path. The lease is enforced by one component (the lock service) and the write is received by another (the storage), and nothing carries the truth from the first to the second."
```

```quiz
id: fn-token-rule
question: "What is the single rule a storage resource enforces to make a fencing token work?"
options:
  - text: "It remembers the highest token it has ever accepted and refuses any write carrying a lower token"
    correct: true
  - text: "It accepts only writes whose token exactly equals the current lease number held by the lock service"
    correct: false
  - text: "It accepts the first write for each token and refuses duplicates of the same token"
    correct: false
  - text: "It refuses any write until the lock service confirms the token over a separate connection"
    correct: false
explain: "The token is monotonic -- each leadership grant gets a strictly larger integer -- so a later leader always carries a bigger token than any earlier one. The storage only needs to track the maximum it has seen and reject anything below it. A stale old leader necessarily carries a token lower than the current leader's (whose write bumped the maximum), so its write is refused automatically. The storage never has to talk to the lock service or reach the old leader; the number on the write is sufficient."
```

```quiz
id: fn-where-checked
question: "Where must the fencing token be checked, and why there?"
options:
  - text: "At the storage/resource that persists the data, because it is the final authority on the write and is reachable at the moment of the write even when the old leader is not"
    correct: true
  - text: "In the leader's own code, since each leader knows its own token"
    correct: false
  - text: "At the lock service, because it issued the token"
    correct: false
  - text: "At the client, which should refuse to send a write with a stale token"
    correct: false
explain: "The check has to be at the one place that sits in the write path and can be trusted. The leader's own code cannot be trusted -- a paused leader runs with stale beliefs and will happily send a stale write. The lock service knows the truth but is not in the write path. The client is on the old leader's side and just as stale. Only the storage both receives the write and can independently reject it, so the rule lives there. This is also why fencing beats a lock you merely hold."
```

```quiz
id: fn-stonith
question: "How does fencing with tokens differ from STONITH, and why is it more robust under a partition?"
options:
  - text: "STONITH kills the old leader and so needs to reach it; fencing refuses its writes at the storage and needs no reachability, so a partition that hides the old leader cannot defeat it"
    correct: true
  - text: "STONITH is a software token while fencing physically powers off the node, which always works"
    correct: false
  - text: "They are the same mechanism under two names"
    correct: false
  - text: "Fencing requires the old leader to cooperate, whereas STONITH does not"
    correct: false
explain: "STONITH removes the threat by destroying the old leader, which is effective only if you can reach it -- and during a partition, the case you most need it for, you may not be able to. Fencing does not touch the old leader at all; it lets the old leader believe and attempt whatever it likes and simply refuses the resulting writes at the storage using the token. Because the enforcement is at the resource rather than at the unreachable node, a partition cannot bypass it. Mature systems use both: STONITH when reachable, fencing so a missed kill is still safe."
```

```mistakes
- mistake: "Relying on a distributed lock or lease to prevent a second writer"
  fix: "A lease stops a well-behaved node, not a paused one. A process that pauses past its lease wakes believing it still holds the lock and writes without re-checking. You need the lock service to hand out a monotonic fencing token and the storage to reject stale tokens; the lock by itself only coordinates nodes that are awake and honest."
- mistake: "Checking the fencing token in the application or the leader rather than at the storage"
  fix: "A stale leader runs stale code and will pass its own check. The token must be enforced by the resource that persists the write -- the final authority in the write path -- because that is the only component that is both trustworthy and present at the moment the write lands. Pushing the check anywhere upstream leaves a gap a paused leader slips through."
- mistake: "Treating STONITH as sufficient on its own"
  fix: "STONITH needs to reach the node it is shooting, and a partition -- the very reason you are failing over -- can put the old leader out of reach while it keeps writing on its side. Pair STONITH with fencing tokens so that a kill you could not deliver still cannot corrupt data: the stale writes are refused at the storage regardless of whether the old leader was ever actually killed."
- mistake: "Letting a returned old PostgreSQL primary rejoin by just restarting it as a standby"
  fix: "After promotion the new leader is on a new timeline, and the old primary diverged at the fork point, so it cannot simply stream forward -- it has WAL the new leader never wrote. Run pg_rewind to rewind it to the divergence point so it can follow the new leader, or rebuild it from a base backup. The timeline id is the fencing token here; pg_rewind is the controlled path back."
```

## Practice

```task
id: xfn-fence-the-stale-write
title: "Fence a returning old leader"
goal: |
  The setup has built two storage resources in `/home/learner/lab/fencing`: `store` (which enforces a
  fencing token) and `store-naive` (which ignores it). Each understands
  `write <token> <value>` and `read`. It reset their data directories and truncated
  `/tmp/evidence.jsonl`.

  Replay the paused-leader attack against both and capture what each resource ends up holding.

  The sequence, against each store in turn: the old leader (token `33`) writes `old-leader`, the new
  leader (token `34`) writes `new-leader`, then the old leader wakes and writes `stale-old` with its
  stale token `33`.

  1. Run the sequence against `store-naive`, then `read` it. Capture `cap naive final=<value read>`.
  2. Run the sequence against `store`. The stale write will be refused; capture
     `cap fenced refused=1` when that third write exits non-zero (and `refused=0` if it unexpectedly
     succeeds). Then `read` the fenced store and capture `cap fenced final=<value read>` on the same
     or a second line.

  The refusal is a definite outcome of the token check, not a race, but capture it so the checks read
  a stable record.
folder: /home/learner/lab/fencing
hints:
  - "`~/lab/fencing/store-naive write 33 old-leader` etc.; the naive store always takes the write, so its final read is whatever was written last."
  - "For the fenced store, branch on the exit status of the stale write: `~/lab/fencing/store write 33 stale-old && cap fenced refused=0 || cap fenced refused=1`."
  - "Read a store into a variable and capture it: `f=$(~/lab/fencing/store read); cap fenced final=$f`."
  - "Use single-word values (old-leader, new-leader, stale-old) so cap records them as clean strings."
setup: |
  mkdir -p /home/learner/lab/fencing
  rm -rf /home/learner/lab/fencing/data /home/learner/lab/fencing/data-naive
  cat > /home/learner/lab/fencing/store-naive <<'EOF'
  #!/bin/sh
  set -u
  d=${STORE_DIR:-$HOME/lab/fencing/data-naive}
  mkdir -p "$d"; v="$d/value"
  case "${1:-}" in
    write) t=$2; val=$3; printf '%s\n' "$val" > "$v"; echo "OK (unfenced) token=$t value=$val" ;;
    read)  cat "$v" 2>/dev/null ;;
    *)     echo "usage" >&2; exit 2 ;;
  esac
  EOF
  cat > /home/learner/lab/fencing/store <<'EOF'
  #!/bin/sh
  set -u
  d=${STORE_DIR:-$HOME/lab/fencing/data}
  mkdir -p "$d"; seen="$d/seen"; v="$d/value"
  [ -f "$seen" ] || echo 0 > "$seen"
  case "${1:-}" in
    write)
      t=$2; val=$3; cur=$(cat "$seen")
      if [ "$t" -lt "$cur" ]; then echo "REFUSED token=$t (seen $cur)"; exit 1; fi
      echo "$t" > "$seen"; printf '%s\n' "$val" > "$v"; echo "OK token=$t value=$val" ;;
    read)  cat "$v" 2>/dev/null ;;
    *)     echo "usage" >&2; exit 2 ;;
  esac
  EOF
  chmod +x /home/learner/lab/fencing/store /home/learner/lab/fencing/store-naive
  : > /tmp/evidence.jsonl
checks:
  - name: "the unfenced store was corrupted by the stale write"
    run: assert-evidence naive --where final=stale-old >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the fenced store refused the stale write"
    run: assert-evidence fenced --where refused=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the fenced store kept the new leader's value"
    run: assert-evidence fenced --where final=new-leader >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the fenced store on disk really holds new-leader"
    run: /home/learner/lab/fencing/store read
    expect: "new-leader"
solution: |
  cd /home/learner/lab/fencing
  ./store-naive write 33 old-leader
  ./store-naive write 34 new-leader
  ./store-naive write 33 stale-old
  n=$(./store-naive read)
  cap naive final=$n
  ./store write 33 old-leader
  ./store write 34 new-leader
  ./store write 33 stale-old && cap fenced refused=0 || cap fenced refused=1
  f=$(./store read)
  cap fenced final=$f
```
