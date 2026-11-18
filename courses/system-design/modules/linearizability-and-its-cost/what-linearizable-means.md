---
id: what-linearizable-means
title: "What linearizable means"
summary: "Replication gives you many copies of the data, but the strongest consistency model asks you to pretend there is exactly one. Linearizability is that pretence made precise: the system behaves as if every read and write took effect instantaneously, at one point between when it was called and when it returned, on a single copy that everyone shares. This lesson defines it in those terms, draws the linearization point, and then shows a concrete history that no single order can explain -- a read that goes backwards in time after a later value was already observed, which is exactly what reading a lagging replica gives you."
minutes: 26
objectives:
  - "Define linearizability as the illusion of one copy on which each operation takes effect atomically at a single instant between its call and its return"
  - "Place each operation's linearization point in its interval and read a history as a search for one valid order"
  - "State the recency guarantee: once a value is read or written, no later operation may observe an older one"
  - "Walk through a non-linearizable history and say exactly which operation breaks it and why"
  - "Tell linearizability (a recency guarantee on one object) apart from serializability (an ordering of multi-object transactions)"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
  - title: "Linearizability: A Correctness Condition for Concurrent Objects (Herlihy & Wing, 1990)"
    url: https://cs.brown.edu/~mph/HerlihyW90/p463-herlihy.pdf
resources:
  - title: "Jepsen: the linearizable consistency model"
    url: https://jepsen.io/consistency/models/linearizable
    kind: reference
    note: "A precise, example-driven statement of linearizability and how it relates to the weaker models around it."
---

You have spent this course making copies. A leader streams its log to followers, a leaderless store
writes to several replicas at once, a cache sits in front of a database. Every one of those exists so
that the data is in more than one place. And now, at the start of the consistency part, you are going
to ask for the opposite: a model where the application can pretend all those copies are a single
value, updated one operation at a time, that every client sees the same way. That pretence is
**linearizability**, and it is the strongest consistency guarantee a single object can offer.

The definition is short and worth saying exactly, because almost every misunderstanding comes from a
looser version of it. A store is linearizable if it behaves as though **there is one copy of the
data**, and **every operation on it takes effect atomically at a single instant** somewhere between
the moment the client called the operation and the moment it returned. That instant is the
operation's **linearization point**. Before the point, the operation has not happened; after it, it
has completely happened and is visible to everyone. There is no in-between, no "half-written", no "my
replica has it and yours does not". The system may be a thousand machines underneath; from the
outside it must be indistinguishable from a single register that one client at a time reaches in to
read or write.

```mermaid
flowchart TB
  subgraph Reality["what is really there"]
    R1[(replica 1)]
    R2[(replica 2)]
    R3[(replica 3)]
  end
  subgraph Illusion["what a linearizable store promises the client"]
    X[("one value x<br/>one operation at a time")]
  end
  Reality -->|hide the copies| Illusion
```

## The linearization point

Each operation is not an instant to the client -- it is an interval. The client sends the request
(the **call**), some unknown amount of time passes while the request travels, waits in a queue, is
processed, and travels back, and then the response arrives (the **return**). Linearizability says that
somewhere inside that interval there is a single point where the operation took effect, and that you
can choose those points so the whole execution reads like a sequence of operations on one value.

```mermaid
sequenceDiagram
  participant A as Client A
  participant X as the single value x
  A->>X: call write(x, 1)
  Note over X: linearization point:<br/>x becomes 1 here
  X-->>A: return ok
```

Two operations that do not overlap in real time are easy: the earlier one's point must come before
the later one's, because the earlier one had already returned before the later one was even called.
Two operations that *do* overlap are the freedom in the model -- their points can fall in either
order, and the store may pick whichever one makes the history explainable. Linearizability is
therefore a question with a yes-or-no answer about a whole recorded execution: **does there exist one
ordering of the operations' points that respects real time and obeys the object's sequential rules?**
If yes, the history is linearizable; if no such order exists, it is not. The next lesson turns that
exact question into a program.

## The recency guarantee

The single most useful consequence of all this has a name: **recency**. Once a write has returned, or
once any client has read a particular value, every operation that *begins* after that moment must see
that value or a newer one -- never an older one. The clock only moves forward. There is no reading
that takes you back to a value the system has already moved past, for anyone, ever.

That is a strong promise, and it is the whole reason you reach for linearizability. It is what lets a
lock be a lock: if acquiring the lock is a write and checking it is a read, recency guarantees that
once I hold it, your check sees that I hold it. It is what lets a leader election stick: once the new
leader is recorded, nobody reads the old one. It is what makes "read your own write" trivially true,
and much more besides. Weaker models give up exactly this -- they let a read return a stale value for
a while -- in exchange for availability and speed, which is the trade the rest of this part measures.

## A history that cannot be linearized

The cleanest way to understand the model is to watch it fail. Here is a recorded execution of three
clients against a single register `x` that starts at `0`. Time runs downward. Each operation is drawn
as the interval between its call and its return.

```mermaid
sequenceDiagram
  participant A as Client A
  participant B as Client B
  participant C as Client C
  participant X as register x (=0)
  A->>X: call write(x, 1)
  X-->>A: return ok
  B->>X: call read(x)
  X-->>B: return 1
  C->>X: call read(x)
  X-->>C: return 0
```

Read it slowly. Client A writes `1` and gets its acknowledgement -- the write is complete. *After*
that, with no overlap, Client B reads and sees `1`. Good: the write happened, a later read saw it.
Then, later still and again with no overlap, Client C reads and sees `0`.

There is no way to place linearization points that explains this. A's write-point must come before
B's read-point, because A returned before B was called, and B saw `1`, so by the time B read, `x` was
`1`. C's read was called after B returned, so C's point comes after B's, so C reads a register that is
already `1`. But C returned `0`. For C to see `0`, the register would have had to go `0 -> 1 -> 0`,
and nobody wrote `0`. The value went **backwards in time** after a newer value had already been
observed, and recency forbids exactly that. This history is not linearizable, and no amount of
reordering the points rescues it, because the operations do not even overlap -- their order is forced
by real time.

You have already produced this exact history in this course without naming it. It is what you get
when B reads the leader (or a fresh replica) and C reads a **lagging follower** whose copy has not yet
applied A's write. Each replica, on its own, is behaving correctly; it is the *pretence of one copy*
that is broken, because the two reads reached two copies that disagreed about how far time had moved.
Asynchronous replication is non-linearizable precisely here, and that is not a bug in the replica --
it is the price of not coordinating on every read.

## Linearizable is not serializable

These two words sound alike and are constantly confused, so pin the difference down now. They answer
different questions and live at different layers.

- **Linearizability** is a *recency* guarantee about **single objects**. It talks about one register,
  one key, one lock, and says reads and writes on it appear in one real-time-respecting order. It says
  nothing about grouping operations together.
- **Serializability** (from the transactions part) is an *isolation* guarantee about **transactions**
  that may touch **many objects**. It says the outcome equals *some* serial order of the whole
  transactions -- but that serial order need not match real time at all. A serializable system is
  allowed to run your transaction "in the past" relative to one that already committed.

```mermaid
flowchart LR
  L["Linearizability<br/>one object<br/>respects real time<br/>(recency)"]
  S["Serializability<br/>many objects / transactions<br/>some serial order<br/>(isolation)"]
  SS["Strict serializability<br/>= both<br/>(Spanner, a single-node DB)"]
  L --> SS
  S --> SS
```

The combination of both -- transactions that are serializable *and* respect real time -- is called
**strict serializability**, and it is what a single-node relational database gives you for free (one
machine has one clock and one copy) and what a system like Spanner works very hard to give you across
the globe. Keeping the two ideas apart matters because a database can be serializable and still return
a stale read, and a store can be linearizable on single keys and have no transactions at all. This
module is about the single-object half: recency, one copy, real time.

Linearizability is the model you want whenever a value must be unambiguous the instant you look at it
-- a lock holder, a leader, a configuration, a sequence number, a unique username. It is also the most
expensive thing to keep across a network, and the next two lessons pay the bill: first by learning to
*test* a recorded history for it mechanically, then by partitioning a linearizable store and watching
it refuse service rather than break the promise.

```quiz
id: wl-definition
question: "What exactly does it mean for a store to be linearizable?"
options:
  - text: "It behaves as if there were a single copy of the data, and each operation takes effect atomically at one instant between when it was called and when it returned"
    correct: true
  - text: "Every replica holds an identical copy of the data at every instant in real time"
    correct: false
  - text: "Reads and writes are spread evenly in time so no two operations ever overlap"
    correct: false
  - text: "Transactions execute in some serial order, though not necessarily the real-time order"
    correct: false
explain: "Linearizability is the illusion of one copy on which every operation is atomic at a single linearization point inside its call-to-return interval. It does not require the replicas to be identical at every instant -- they never are -- only that no client can tell, because the externally visible history can be explained by one real-time-respecting order on one value. Operations are allowed to overlap; that overlap is the freedom the model has in ordering their points. And a serial order that ignores real time is serializability, a different guarantee at the transaction layer."
```

```quiz
id: wl-backwards-read
question: "A register x starts at 0. Client A writes x=1 and gets ok. After A returns, B reads and sees 1. After B returns, C reads and sees 0. Why is this history not linearizable?"
options:
  - text: "Once B observed 1, recency requires every later operation to see 1 or newer; C begins after B returned yet sees 0, so the value went backwards in time, which no ordering of linearization points can produce without a write of 0"
    correct: true
  - text: "Because the three operations overlap, and linearizability forbids any overlapping operations"
    correct: false
  - text: "Because C read the value faster than the network could deliver A's write"
    correct: false
  - text: "It is linearizable: C simply read before A's write, so seeing 0 is correct"
    correct: false
explain: "The operations do not overlap, so real time forces their order: A before B before C. B saw 1, so x was 1 by B's point; C's point comes after B's, so C must see 1 or newer. Seeing 0 would require x to go 0 to 1 to 0, and nobody wrote 0. This is the recency violation, and it is exactly what you get when B reads a fresh copy and C reads a lagging follower -- asynchronous replication is non-linearizable here."
```

```quiz
id: wl-recency
question: "What is the recency guarantee that linearizability provides?"
options:
  - text: "Once a value has been written (and returned) or read by anyone, every operation that begins afterwards must observe that value or a newer one, never an older one"
    correct: true
  - text: "Every read returns the value that was most recently sent, measured by the client's local wall clock"
    correct: false
  - text: "Writes are applied to every replica within a bounded number of milliseconds"
    correct: false
  - text: "Each client always reads the last value it personally wrote, but may see stale values from others"
    correct: false
explain: "Recency is about the whole system's single logical clock of operations, not any machine's wall clock and not a bounded replication delay. After a value becomes visible to anyone, time has moved past the old value for everyone, so no later operation may return it. The last clause describes read-your-writes, a much weaker session guarantee that does not stop you reading another client's stale value."
```

```quiz
id: wl-vs-serializable
question: "How do linearizability and serializability differ?"
options:
  - text: "Linearizability is a recency guarantee on single objects that respects real-time order; serializability is an isolation guarantee on multi-object transactions that only requires some serial order, which need not match real time"
    correct: true
  - text: "They are the same guarantee under two names; most systems use them interchangeably"
    correct: false
  - text: "Linearizability concerns transactions while serializability concerns single reads and writes"
    correct: false
  - text: "Serializability is strictly stronger than linearizability and always implies it"
    correct: false
explain: "The two live at different layers and answer different questions. Linearizability orders single-object operations and insists on real time (recency). Serializability orders whole transactions and only needs the result to equal some serial schedule, possibly in the past relative to real time. Neither implies the other: a serializable database can still return a stale read, and a linearizable key-value store may have no transactions at all. Having both at once is strict serializability."
```
