---
id: when-each-wins
title: "When each wins"
summary: "A B-tree and an LSM-tree are not better or worse than each other; they sit at different corners of the RUM triangle, and the right one depends entirely on the shape of your workload. This lesson turns the trade-offs of the last three lessons into a decision you can defend with numbers: read the read/write mix, the re-read pattern, the latency target and the space budget, and the structure chooses itself. It maps the two structures onto the real systems you will actually deploy, warns against the usual mistakes, and ends with a task that classifies real workloads by the amplification that hurts each one."
minutes: 30
objectives:
  - Read a workload's read/write ratio, re-read pattern, latency target and space budget as the inputs to the choice
  - Choose a B-tree for read-heavy, update-in-place, latency-sensitive OLTP and defend it with the amplification numbers
  - Choose an LSM-tree for write-heavy, ingest-dominated, append-mostly workloads and defend it the same way
  - Map each structure onto the real databases and engines that use it
  - "Avoid the common mistakes: picking by popularity, ignoring the re-read pattern, or forgetting compaction is a dial"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Storage and Retrieval"
    url: https://dataintensive.net/
  - title: "Designing Access Methods: The RUM Conjecture (Athanassoulis et al., 2016)"
    url: https://stratos.seas.harvard.edu/files/stratos/files/rum.pdf
resources:
  - title: "Database Internals -- Part I, comparison and tuning"
    url: https://www.databass.dev/
    kind: book
  - title: "RocksDB Tuning Guide"
    url: https://github.com/facebook/rocksdb/wiki/RocksDB-Tuning-Guide
    kind: guide
---

You now know what each structure costs: the B-tree rewrites a page per update and reads a predictable
handful of pages per lookup with near-one space; the LSM appends tiny sequential writes and pays in
reads that probe several files and space that holds dead versions until compaction. The RUM conjecture
told you no structure wins all three. So the engineering question is never "which is better" -- it is
"which cost can my workload afford to pay, and which would hurt it most." Answer that and the structure
chooses itself.

## The inputs to the decision

Four properties of a workload decide it, and all four are things you can measure or estimate before
writing a line of schema.

The **read/write ratio** is the first cut. A workload that writes far more than it reads wants the
structure whose writes are cheap -- the LSM. A workload that reads far more than it writes, or reads
and writes about equally, wants the structure whose reads are cheap and predictable -- the B-tree. This
is the single biggest lever, and it is why "write-heavy" and "read-heavy" are the first words in any
honest answer.

The **re-read pattern** sharpens it. Writes that are rarely read back soon, or read only in large
recent-range scans -- metrics, events, logs, append-mostly data -- suit the LSM, because the read
amplification you are deferring is a cost you may rarely pay, and recent data sits in the newest, few
files. Writes to keys that are immediately and repeatedly read back, especially point reads of
arbitrary old keys, suit the B-tree, because every one of those reads would pay the LSM's probe-several-
files tax.

The **latency target** matters because the two structures fail differently under pressure. A B-tree's
read latency is flat and predictable -- the same tree height every time -- which is what a tight p99
needs. An LSM's read latency is variable: a key in the memtable is instant, a key that forces a probe
through many SSTables or a compaction running under the read is slow, so its tail is longer and spikier.
If your SLO is a hard p99 on point reads, that variance is a real cost.

The **space budget** is the last input. If storage is tight or expensive, the B-tree's near-one space
amplification beats the LSM's dead-version overhead -- though an LSM compacted aggressively (leveled)
narrows the gap, and LSMs usually compress their immutable SSTables better than a B-tree compresses
live pages, so on raw bytes the LSM can even win once compacted. Measure, do not assume.

```mermaid The workload shape chooses the structure
flowchart TB
  START["characterise the workload"] --> Q1{"write-heavy and<br/>ingest-dominated?"}
  Q1 -->|yes| Q2{"reads mostly recent<br/>or large range scans?"}
  Q2 -->|yes| LSM["LSM-tree:<br/>cheap sequential writes,<br/>read cost rarely paid"]
  Q2 -->|"no, random point reads<br/>of old keys"| CARE["LSM still possible,<br/>but budget for read amp<br/>(Bloom filters, compaction)"]
  Q1 -->|"no: read-heavy or<br/>update-in-place, tight p99"| BT["B-tree:<br/>flat predictable reads,<br/>in-place updates, tight space"]
```

## The mapping to real systems

The structures are not abstractions you choose in a vacuum; each ships inside systems you deploy.

B-trees are under the general-purpose relational databases: **PostgreSQL**, **MySQL's InnoDB**,
**SQLite**, **Oracle**, **SQL Server**. If your workload is OLTP -- transactions, foreign keys, mixed
reads and in-place updates, a hard latency target -- you are almost certainly reaching for one of
these, and you are reaching for a B-tree. It is the default precisely because the default workload is
read-and-update-heavy and latency-sensitive.

LSM-trees are under the write-optimised and horizontally-scaled stores: **RocksDB** and **LevelDB**
(embedded engines), **Cassandra** and **ScyllaDB** (wide-column), **HBase** and **BigTable**
(column-family), **InfluxDB** (time-series), and **MyRocks** (MySQL with a RocksDB engine instead of
InnoDB, chosen when write volume and space-via-compression beat InnoDB's read predictability). The log
at the heart of **Kafka** is the same idea taken to its limit: an append-only sequential structure
whose whole job is to ingest writes fast and serve them back as ordered scans.

```mermaid The two families
stateDiagram-v2
  [*] --> BTree
  [*] --> LSM
  BTree --> Postgres
  BTree --> InnoDB
  BTree --> SQLite
  BTree --> Oracle
  LSM --> RocksDB
  LSM --> Cassandra
  LSM --> HBase
  LSM --> InfluxDB
  LSM --> MyRocks
```

## It is a spectrum, and compaction is the dial

Do not read any of this as a wall between two camps. The two structures are the ends of a spectrum and
real engines slide along it. An LSM's **compaction strategy** is a tuning knob that moves it toward the
B-tree's corner or away from it: **leveled** compaction keeps few overlapping files, so read and space
amplification are low and write amplification is high -- an LSM made to read more like a B-tree.
**Size-tiered** compaction merges less often, so write amplification is low and read and space
amplification are high -- an LSM leaning hard into its write advantage. Choosing the strategy *is*
choosing where in the RUM triangle your LSM sits, and getting it wrong is how teams end up with an LSM
that writes cheaply and reads terribly, or one that compacts so hard it has no write advantage left.

B-trees have their own softer knobs -- fill factor to leave room for in-place growth, write batching and
group commit to amortise the WAL -- but they cannot become write-optimised the way an LSM can become
read-optimised. The deepest version of the point is this: the question is not only "B-tree or LSM" but
"where in the triangle", and the amplification numbers from the last lesson are how you locate the
answer. When you can say "this workload is 20:1 writes to reads, reads are recent-range only, space is
cheap, so I want low write amplification and I will pay read and space, therefore an LSM with
size-tiered compaction", you have designed the storage layer rather than guessed it.

```quiz
id: we-write-heavy
question: "A workload ingests 500,000 sensor readings per second, keeps them for 30 days, and reads them only as range scans over the last few hours. Which structure, and why?"
options:
  - text: "LSM-tree: the workload is overwhelmingly write-heavy, so low write amplification matters most, and the reads are recent-range scans that hit the newest few files, so the deferred read cost is rarely paid"
    correct: true
  - text: "B-tree: the predictable read latency is essential for a time-series workload"
    correct: false
  - text: "B-tree: 500,000 writes per second needs in-place updates to keep the index small"
    correct: false
  - text: "Either works equally well; the ingest rate does not favour one structure"
    correct: false
explain: "This is the textbook LSM workload. Writes dominate by orders of magnitude, so the structure with cheap sequential writes wins -- an in-place page store would drown in write amplification at that rate. The reads are recent-range scans, which touch the newest SSTables where the recent data lives, so the LSM's read amplification is a cost this workload mostly avoids. Time-series stores like InfluxDB and Cassandra are LSMs for exactly this reason."
```

```quiz
id: we-read-heavy
question: "A user-account service does 95% point reads by primary key and 5% in-place updates to existing rows, with a hard 10 ms p99 on reads and a tight storage budget. Which structure?"
options:
  - text: "B-tree: reads dominate and need a flat, predictable latency, updates are in place with no accumulation, and near-one space amplification fits the storage budget"
    correct: true
  - text: "LSM-tree: the 5% writes should be optimised with cheap sequential appends"
    correct: false
  - text: "LSM-tree: a hard p99 is easier to hit with a memtable serving recent reads"
    correct: false
  - text: "Either; at 95% reads the structure does not matter"
    correct: false
explain: "Reads dominate and carry a hard tail target, which is the B-tree's home: every point read is the same tree height, so the p99 is flat and predictable, whereas an LSM's read latency varies with how many files a key forces it to probe and whether compaction is running. The updates are in place to existing keys, so the B-tree accumulates nothing, and its near-one space amplification respects the budget. Optimising the 5% of writes at the cost of the 95% of reads and the latency SLO would be the wrong trade."
```

```quiz
id: we-compaction-dial
question: "Your LSM reads too slowly and uses too much disk, but writes are fine. Which compaction change helps, and what does it cost?"
options:
  - text: "Switch toward leveled compaction: it keeps fewer overlapping files, lowering read and space amplification, at the cost of higher write amplification"
    correct: true
  - text: "Switch toward size-tiered compaction: it merges less often, which lowers read amplification"
    correct: false
  - text: "Disable compaction entirely so the engine spends no IO on merging"
    correct: false
  - text: "Nothing in compaction affects reads; add more memtables instead"
    correct: false
explain: "Compaction is the dial across the RUM triangle. Leveled compaction keeps few, non-overlapping files per level, so a read probes fewer files (lower read amplification) and dead versions are reclaimed sooner (lower space amplification) -- paid for by rewriting data more often (higher write amplification). Since writes are fine and reads and space are the problem, spending write amplification to buy them back is exactly right. Disabling compaction would make both problems unbounded."
```

```quiz
id: we-mistake
question: "What is the mistake in 'we'll use Cassandra because it's web-scale and fast' for a transactional account ledger with heavy point reads and a strict p99?"
options:
  - text: "It picks an LSM by reputation rather than by workload; a read-heavy, latency-sensitive, in-place-update workload is a B-tree workload, and the LSM's variable read tail and space overhead work against it"
    correct: true
  - text: "There is no mistake; an LSM is faster than a B-tree at everything"
    correct: false
  - text: "The mistake is Cassandra specifically; any other LSM would be correct here"
    correct: false
  - text: "The mistake is using a database at all for a ledger"
    correct: false
explain: "The reasoning skips the only thing that matters -- the workload shape -- and substitutes popularity. A transactional ledger with heavy point reads and a strict p99 is read-and-update-heavy and latency-sensitive, which is the B-tree's corner: flat read latency, in-place updates, tight space. An LSM's strength is write throughput, which this workload does not need, and its weaknesses -- a variable read tail and space held by dead versions -- are precisely the costs this workload cannot afford. Choose by the read/write mix, the re-read pattern, the latency target and the space budget, not by the name."
```

## Practice

```task
id: we-classify-workloads
title: "Classify real workloads by the cost that hurts each one"
goal: |
  Work in `/home/learner/lab/choose`. Below are four workloads. For each, decide whether a B-tree or an
  LSM-tree is the better storage structure, reasoning from the read/write mix, the re-read pattern, the
  latency target and the space budget -- not from any product name.

  Write a file `answers.txt` with exactly four lines, each `<name> <engine>` where `<engine>` is
  `btree` or `lsm`:

  1. `metrics-ingest` -- 400k time-series points per second, kept 14 days, read only as range scans
     over the last few hours, storage is cheap and plentiful.
  2. `account-profiles` -- 90% point reads by primary key, 10% in-place updates to existing rows, a
     hard 15 ms p99 on reads, a tight and costly storage budget.
  3. `audit-events` -- an append-only stream of immutable events, write-dominated, read occasionally in
     large sequential sweeps for compliance.
  4. `shopping-cart` -- constant small read-modify-write updates to existing cart rows inside
     transactions, point reads of arbitrary carts, predictable low read latency required.

  Write one line per workload, in any order. For example a line reads `metrics-ingest lsm`.
folder: /home/learner/lab/choose
setup: |
  mkdir -p /home/learner/lab/choose
  rm -f /home/learner/lab/choose/answers.txt
hints:
  - "Start from the read/write ratio: write-dominated and ingest-heavy leans LSM, read-heavy or balanced-with-a-tight-p99 leans B-tree."
  - "The re-read pattern is the tiebreaker: recent-range-only reads forgive an LSM's read amplification; random point reads of old keys punish it."
  - "In-place updates to existing rows with a hard latency target and a tight space budget is the B-tree's corner every time."
checks:
  - name: "metrics-ingest is an LSM workload"
    run: cd /home/learner/lab/choose && test -s answers.txt && grep -qx "metrics-ingest lsm" answers.txt && echo PASS
    expect: "PASS"
  - name: "account-profiles is a B-tree workload"
    run: cd /home/learner/lab/choose && grep -qx "account-profiles btree" answers.txt && echo PASS
    expect: "PASS"
  - name: "audit-events is an LSM workload"
    run: cd /home/learner/lab/choose && grep -qx "audit-events lsm" answers.txt && echo PASS
    expect: "PASS"
  - name: "shopping-cart is a B-tree workload"
    run: cd /home/learner/lab/choose && grep -qx "shopping-cart btree" answers.txt && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/choose
  cat > answers.txt <<'EOF'
  metrics-ingest lsm
  account-profiles btree
  audit-events lsm
  shopping-cart btree
  EOF
```
