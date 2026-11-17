---
id: rebalancing-strategies
title: "Rebalancing strategies"
summary: "A partitioned store is balanced on the day you size it and never again: nodes get added, data grows unevenly, a hot shard outgrows its machine. Rebalancing is how the system moves partitions around to even the load back out, and the strategy you picked at design time decides how violent that move is. This lesson contrasts the three real strategies -- a fixed number of partitions, dynamic partitions that split and merge with the data, and a count that grows in proportion to the nodes -- and the one anti-strategy, hash mod N, that moves almost everything. You run a simulation that counts the keys moved when a node joins under fixed-count versus mod N, and see the fixed-count number come out near one fifth while mod N moves four fifths of the keys."
minutes: 30
objectives:
  - "Explain why hash mod N forces almost every key to move when the node count changes"
  - "Describe fixed-count partitioning and why only whole partitions move when a node joins"
  - "Describe dynamic partitioning (split on growth, merge on shrink) and what problem it solves that a fixed count does not"
  - "Describe partitioning proportional to nodes, and why it needs hash-based boundaries"
  - "Say when a rebalance is triggered under each strategy, and why fully automatic rebalancing is dangerous"
  - "Simulate a node join and count the keys moved under fixed-count versus mod N"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Sharding: Rebalancing Partitions (Chapter 7)"
    url: https://dataintensive.net/
resources:
  - title: "Elasticsearch: Size your shards"
    url: https://www.elastic.co/guide/en/elasticsearch/reference/current/size-your-shards.html
    kind: guide
    note: "A fixed-count system in the wild: why the shard count is set up front and hard to change later."
  - title: "Apache HBase region splitting and merging"
    url: https://hbase.apache.org/book.html#regions.arch
    kind: reference
    note: "Dynamic partitioning in practice: regions split when they grow past a threshold."
---

A partitioned store is balanced exactly once: the moment you lay it out. After that the world pushes
it off balance. You add a node and want it to carry its share. One partition grows faster than the
rest because the keys in its range turned out to be popular. A machine dies and its partitions have to
land somewhere. **Rebalancing** is the process that moves partitions between nodes to flatten the load
again, and the strategy you chose when you first partitioned the data decides how expensive that move
is -- whether it nudges a fifth of the keys or picks up almost all of them.

Every rebalance has to meet three requirements, and they are in tension. After it finishes the load
should be spread roughly evenly across nodes. While it runs the database must keep serving reads and
writes -- you cannot take the store down to reshuffle it. And it should move no more data than it has
to, because every byte moved costs network bandwidth and disk I/O that the foreground traffic needs.
The next lesson measures that cost directly; this one is about the strategies that keep it small, and
the one that does not.

## The anti-strategy: hash mod N

The obvious way to spread keys over `N` nodes is to hash the key and take the remainder modulo `N`:
`node = hash(key) % N`. It is dead simple and it balances beautifully -- a good hash scatters keys
evenly, so every node gets its share. It is also close to the worst possible choice for a system that
will ever change size, and the reason is in the arithmetic.

`N` is baked into the placement of every key. Add one node and `N` becomes `N+1`, so the divisor in
every lookup changes, and a key stays put only in the rare case that `hash(key) % N` happens to equal
`hash(key) % (N+1)`. For almost every key those two remainders differ, so almost every key has to
move to a new node. Going from four nodes to five does not move a fifth of the data; it moves roughly
four fifths of it. The whole cluster spends hours shipping data to itself just to add one machine, and
during that storm it is slow for everyone.

```mermaid
flowchart TB
  K["key with a fixed hash"] --> M4["hash % 4 -> node A"]
  K --> M5["hash % 5 -> node C"]
  M4 --> X["divisor changed, so the<br/>remainder changed: the key moves"]
  M5 --> X
  X --> R["a node join remaps<br/>almost every key"]
```

So the point of the three real strategies below is not better balance -- mod N balances fine -- but
*stability*: moving as few keys as possible when the set of nodes changes. The ring lesson earlier in
this part solved this for a hash space; here we look at how production databases solve it for
partitions.

## Strategy one: a fixed number of partitions

The trick that fixes mod N is to stop dividing by the node count at all. Create a large, fixed number
of partitions up front -- many more than you have nodes -- and assign several partitions to each node.
A ten-node cluster might have a thousand partitions, a hundred to a node. The key-to-partition map
never changes: a key always belongs to the same partition, computed once, forever. Only the
*partition-to-node* assignment moves.

When you add a node, it steals a few whole partitions from each existing node until the counts even
out, and nothing else budges. Add the eleventh node to that cluster and it takes about ninety
partitions, a few from each of the other ten, and every key inside a partition that did not move stays
exactly where it was. Only entire partitions cross the wire, and only enough of them to give the new
node its share.

```mermaid
flowchart LR
  subgraph before["4 nodes, 256 fixed partitions"]
    n0["node 0: 64 parts"]
    n1["node 1: 64 parts"]
    n2["node 2: 64 parts"]
    n3["node 3: 64 parts"]
  end
  before --> add["node 4 joins"]
  add --> after["each old node gives up<br/>~13 partitions; node 4 ends<br/>with ~51; keys in the other<br/>~205 partitions never move"]
```

This is what Elasticsearch, Riak, Couchbase and Voldemort do. The price is that the partition count is
a decision you make once and live with. Too few partitions and you cap the number of nodes you can
ever spread them over -- a thousand partitions can use at most a thousand nodes. Too many and each one
carries fixed overhead (open files, metadata, management traffic) whether or not it holds much data.
And because the count is fixed while the dataset is not, a partition's size tracks the total data
volume: a store that grows a hundredfold ends up with partitions a hundred times larger than you first
sized, which is slow to move when one finally does have to be rebalanced. You are choosing the
partition count for a future dataset you cannot see yet.

## Strategy two: dynamic partitioning

Dynamic partitioning throws out the fixed count and lets the number of partitions follow the data. A
partition that grows past a configured size -- HBase defaults to around 10 GB -- **splits** into two
partitions of roughly half the data each, and the halves can then be handed to different nodes. A
partition that shrinks below a threshold, because data was deleted, **merges** with an adjacent one.
The number of partitions is small when the dataset is small and large when it is large, so each
partition stays within a size band no matter how the total grows.

```mermaid
stateDiagram-v2
  [*] --> OnePartition: empty database
  OnePartition --> Splitting: grows past the split threshold
  Splitting --> TwoPartitions: one becomes two halves
  TwoPartitions --> More: each half can split again
  More --> Merging: data deleted, a partition shrinks
  Merging --> Fewer: adjacent partitions merge
```

This is HBase, RethinkDB, and MongoDB after its early versions. It suits key-range partitioning
especially well, because a range partition can be cut at a key that divides its data in half, and it
works for hash partitioning too. The thing it buys you that a fixed count cannot is adaptation: you
never have to guess the right number of partitions, because the store grows and shrinks its own count
to match the data.

The catch is the empty start. A brand-new database has no data, so it has one partition on one node,
and every write lands on that single node until it finally grows big enough to split -- the rest of
the cluster sits idle through the first burst of load. Systems that care about this let you
**pre-split**: declare a set of split points at creation so the table starts with several partitions
spread across nodes, which only works if you already know roughly how the keys will be distributed.

## Strategy three: proportional to nodes

The third strategy ties the partition count to the *node* count instead of the data: a fixed number of
partitions **per node**. Cassandra and the Ketama scheme do this. With the count per node fixed, the
total number of partitions grows as you add nodes, and each partition shrinks as the cluster grows,
which keeps partition size stable as the cluster scales out even though the dataset is also growing.

When a new node joins, it picks a fixed number of existing partitions at random and splits each one,
taking half of each and leaving the other half behind. The randomness can produce an unfair split, but
averaged over many partitions it evens out. Because the new node chooses split points by carving up the
hash ranges of existing partitions, this strategy requires **hash-based** partitioning -- the boundaries
have to come from the hash space, which is exactly the consistent-hashing picture from the ring lesson
with a fixed number of ranges per node rather than per key.

```mermaid
flowchart TB
  J["new node joins"] --> P["pick a fixed number of<br/>existing partitions at random"]
  P --> S["split each chosen partition<br/>at a hash boundary"]
  S --> T["take half of each;<br/>partition count grows with nodes"]
```

## When does each one actually rebalance

The three strategies differ not just in how much moves but in *what triggers* the move:

- **Fixed-count** rebalances only when the **set of nodes** changes -- a node is added or removed.
  Growing data does not trigger anything; it just makes the existing, fixed partitions larger.
- **Dynamic** rebalances when a **partition crosses a size threshold** -- the split and merge are
  driven by data volume, independent of the node count. Adding a node then moves some of the existing
  partitions to it.
- **Proportional** rebalances on a **node join or leave**, like fixed-count, but the join itself
  creates new partitions by splitting, so the partition count changes at the same time.

And across all of them sits one hard operational lesson: **do not make rebalancing fully automatic.**
Rebalancing is expensive -- it reroutes requests and moves large amounts of data -- and an automatic
rebalancer that reacts to a node going quiet can be disastrous. A node under heavy load is slow to
respond to health checks; an automatic system decides it is dead and starts rebalancing its partitions
away; that rebalance adds load to an already struggling cluster, which makes more nodes look dead,
which triggers more rebalancing. That is a cascading failure, and it is why mature systems keep a human
in the loop: the system proposes a rebalance plan, a person looks at it and clicks go. Slower, and far
harder to turn into an outage at three in the morning.

## Counting the keys that move

Talk about "a fifth versus four fifths" is cheap; the point lands when you count. Simulate a cluster
two ways over the same keys -- fixed-count partitioning and plain hash mod N -- then add a node and
count how many keys change hands under each. The simulation is pure arithmetic, so the numbers are the
same on every machine.

Lay out 25,600 keys over 256 fixed partitions (a hundred keys each), assigned round-robin to four
nodes. The same keys, placed by `hash % 4`, stand in for mod N:

```sh runnable
mkdir -p ~/lab/rebal && cd ~/lab/rebal
cat > sim.py <<'PY'
P = 256
KEYS_PER_PART = 100
NKEYS = P * KEYS_PER_PART            # 25600

# Fixed-count: key -> partition = k % P (never changes). Partition -> node is
# what moves. Start with 4 nodes, owner = partition % 4.
owner_before = {p: p % 4 for p in range(P)}

# Add a 5th node (id 4). Move P//(N+1) whole partitions to it to rebalance:
# that is the share the new node needs, taken from the existing nodes.
N = 4
move = P // (N + 1)                  # 51
moved = set(range(P - move, P))      # a block of 51 whole partitions
owner_after = dict(owner_before)
for p in moved:
    owner_after[p] = 4

fixed_moved = sum(1 for k in range(NKEYS)
                  if owner_before[k % P] != owner_after[k % P])

# Mod N: key k lives on node k % N directly, no partitions. 4 -> 5 nodes.
modn_moved = sum(1 for k in range(NKEYS) if (k % 4) != (k % 5))

print("partitions_moved", move)
print("fixed_keys_moved", fixed_moved)
print("modn_keys_moved", modn_moved)
print("total_keys", NKEYS)
PY
```

Run it and read the two numbers side by side:

```console runnable
$ cd ~/lab/rebal && python3 sim.py
partitions_moved 51
fixed_keys_moved 5100
modn_keys_moved 20480
total_keys 25600
```

Fixed-count moves 5,100 keys -- the 51 whole partitions handed to the new node, a hundred keys each,
almost exactly one fifth, which is `1/(N+1)` for a join that takes a node count from four to five. Mod
N moves 20,480 keys, four fifths of everything, because changing the divisor from four to five reshuffles
nearly every remainder. Same keys, same join, same balance afterwards; one strategy ships a fifth of the
data and the other ships four fifths. That gap is the entire argument against mod N, and it is why
every real system picks one of the three strategies above instead.

```quiz
id: rs-mod-n
question: "Why is `node = hash(key) % N` a poor way to assign keys when the cluster will change size?"
options:
  - text: "Changing N changes the divisor in every lookup, so almost every key's remainder changes and almost every key has to move"
    correct: true
  - text: "The hash function is not uniform, so some nodes get far more keys than others"
    correct: false
  - text: "It cannot be computed quickly enough at request time for a large cluster"
    correct: false
  - text: "It requires a central coordinator to store the mapping for every key"
    correct: false
explain: "Mod N balances load fine -- a good hash spreads keys evenly. The problem is stability under change: N is embedded in the placement of every key, so adding or removing a node changes the divisor, and a key keeps its node only when hash(key) % N happens to equal hash(key) % (N+1), which is rare. Going from four nodes to five moves roughly four fifths of the keys, as the simulation shows, which is why the real strategies avoid dividing by the node count."
```

```quiz
id: rs-fixed-count
question: "In fixed-count partitioning, what moves when a node joins, and what stays put?"
options:
  - text: "A few whole partitions move to the new node; the key-to-partition map never changes, so every key in a partition that did not move stays where it was"
    correct: true
  - text: "Every key is rehashed against the new partition count and most keys move"
    correct: false
  - text: "The partitions split in half and each half is reassigned"
    correct: false
  - text: "Nothing moves until a partition crosses a size threshold"
    correct: false
explain: "With a fixed count, a key belongs to the same partition forever -- that mapping is computed once and never recomputed. Only the assignment of partitions to nodes changes: the joining node steals enough whole partitions from the existing nodes to even out the counts, and everything in the untouched partitions is undisturbed. That is why the join moves only about 1/(N+1) of the keys rather than almost all of them."
```

```quiz
id: rs-dynamic
question: "What does dynamic partitioning (split on growth, merge on shrink) give you that a fixed partition count does not?"
options:
  - text: "The partition count follows the data volume, so partitions stay within a size band as the dataset grows instead of ballooning with it"
    correct: true
  - text: "It moves fewer keys than any other strategy when a node joins"
    correct: false
  - text: "It removes the need for a key-to-partition mapping entirely"
    correct: false
  - text: "It guarantees every node always holds exactly the same number of keys"
    correct: false
explain: "With a fixed count, partition size tracks the total data: a hundredfold growth makes every partition a hundred times bigger than you sized it. Dynamic partitioning splits a partition once it passes a threshold and merges one that falls below, so the number of partitions grows and shrinks with the data and each partition stays in a sensible size band. The cost is the empty-start problem: a new table has one partition on one node until the first split, unless you pre-split."
```

```quiz
id: rs-auto-danger
question: "Why do mature systems avoid fully automatic rebalancing in response to a node that stops answering?"
options:
  - text: "A slow node under load can be mistaken for a dead one; rebalancing its data away adds load, makes more nodes look dead, and cascades into a wider failure"
    correct: true
  - text: "Automatic rebalancing always moves more data than a manual plan would"
    correct: false
  - text: "The rebalancer cannot compute a balanced assignment without human input"
    correct: false
  - text: "Automatic rebalancing corrupts data that manual rebalancing does not"
    correct: false
explain: "Rebalancing is expensive: it reroutes requests and ships large amounts of data, competing with foreground traffic. If an automatic system treats a node that is merely slow to answer a health check as dead and starts moving its partitions, that extra load can push more nodes past their own health-check deadline, which triggers more rebalancing -- a feedback loop that turns one slow node into a cluster-wide outage. Keeping a human to approve the plan is slower and much harder to turn into a cascade."
```

## Practice

```task
id: rs-count-the-move
title: "Count the keys that move under each strategy"
goal: |
  Work in `/home/learner/lab/rebal/count`. The setup has written `sim.py`, which lays out 25,600 keys
  over 256 fixed partitions on four nodes and also places the same keys by `hash % 4`, then adds a
  fifth node and counts the keys that move under each scheme.

  Run the simulation and pull its numbers into four single-line files:

  1. `parts.txt`: the number of whole partitions handed to the new node under fixed-count.
  2. `fixed.txt`: the number of keys that move under fixed-count partitioning.
  3. `modn.txt`: the number of keys that move under hash mod N.
  4. `verdict.txt`: the single word `FIXED_WINS` if `fixed.txt` is strictly smaller than `modn.txt`,
     written only when that holds.

  The simulation is pure arithmetic, so the counts are identical on every machine -- these are
  invariants of the two strategies, not measurements of your box.
folder: /home/learner/lab/rebal/count
setup: |
  mkdir -p /home/learner/lab/rebal/count
  rm -f /home/learner/lab/rebal/count/*.txt
  cat > /home/learner/lab/rebal/count/sim.py <<'PY'
  P = 256
  KEYS_PER_PART = 100
  NKEYS = P * KEYS_PER_PART

  owner_before = {p: p % 4 for p in range(P)}
  N = 4
  move = P // (N + 1)
  moved = set(range(P - move, P))
  owner_after = dict(owner_before)
  for p in moved:
      owner_after[p] = 4

  fixed_moved = sum(1 for k in range(NKEYS)
                    if owner_before[k % P] != owner_after[k % P])
  modn_moved = sum(1 for k in range(NKEYS) if (k % 4) != (k % 5))

  print("partitions_moved", move)
  print("fixed_keys_moved", fixed_moved)
  print("modn_keys_moved", modn_moved)
  print("total_keys", NKEYS)
  PY
hints:
  - "Run it once into a file -- `python3 sim.py > out.txt` -- then read each number out of `out.txt` with grep and awk."
  - "`awk '/fixed_keys_moved/ {print $2}' out.txt` prints just the count on that line."
  - "For the verdict, compare the two counts in the shell: `[ \"$(cat fixed.txt)\" -lt \"$(cat modn.txt)\" ] && echo FIXED_WINS > verdict.txt`."
checks:
  - name: "The new node took 51 whole partitions"
    run: cd /home/learner/lab/rebal/count && test -s parts.txt && cat parts.txt
    expect: "51"
  - name: "Fixed-count moved about a fifth of the keys"
    run: cd /home/learner/lab/rebal/count && test -s fixed.txt && cat fixed.txt
    expect: "5100"
  - name: "Mod N moved about four fifths of the keys"
    run: cd /home/learner/lab/rebal/count && test -s modn.txt && cat modn.txt
    expect: "20480"
  - name: "Fixed-count moved strictly less than mod N"
    run: cd /home/learner/lab/rebal/count && test -s verdict.txt && cat verdict.txt
    expect: "FIXED_WINS"
solution: |
  cd /home/learner/lab/rebal/count
  python3 sim.py > out.txt
  awk '/partitions_moved/ {print $2}' out.txt > parts.txt
  awk '/fixed_keys_moved/ {print $2}' out.txt > fixed.txt
  awk '/modn_keys_moved/ {print $2}' out.txt > modn.txt
  [ "$(cat fixed.txt)" -lt "$(cat modn.txt)" ] && echo FIXED_WINS > verdict.txt
```

```command
id: rs-move-fraction
question: "A fixed-count cluster goes from 4 nodes to 5. Written as a fraction of N+1, roughly what share of the keys moves to the new node? Give the fraction."
accept:
  - "1/5"
  - "1/(N+1)"
  - "1/(n+1)"
placeholder: "1/?"
explain: "The joining node needs its fair share of the partitions, which for a cluster going from N to N+1 nodes is 1/(N+1) of them -- here 1/5. Because the key-to-partition map never changes, that is also the share of keys that move: about a fifth, versus the four fifths that mod N would move for the same join."
```

## What to carry away

The strategy you pick when you first partition is a bet about how the cluster will change. Hash mod N
bets it never will, and loses the moment you add a node. A fixed, large partition count moves only
whole partitions and only when the node set changes, at the cost of guessing that count up front.
Dynamic partitioning lets the count follow the data so you never guess, at the cost of an idle start.
Proportional partitioning ties the count to the nodes so partition size stays put as you scale, at the
cost of needing hash boundaries. And whichever you choose, the rebalance itself is expensive enough
that you let a human pull the trigger. The next lesson stops counting keys and starts measuring the
real bill -- the bytes that cross the wire and the latency the move adds to everyone else.
