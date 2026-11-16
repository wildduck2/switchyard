---
id: lamport-clocks
title: "Lamport clocks"
summary: "The clocks module left you with a rule: do not order events across nodes by a wall clock, because two wall clocks never agree. Lamport's answer, from 1978, is to stop measuring time and start counting events. A Lamport clock is one integer per process, bumped on every event and carried on every message, and it has exactly one guarantee -- if one event could have caused another, its number is smaller. This lesson builds the clock from its three rules, runs it over three processes exchanging messages, and then spends as long on what it cannot tell you as on what it can: a smaller number does not mean an earlier cause, so a Lamport clock gives you a usable total order but can never say whether two events were causally related or merely concurrent."
minutes: 32
objectives:
  - "State the happened-before relation and the three rules that update a Lamport clock"
  - "Run a Lamport clock over several processes and read off a total order consistent with causality"
  - "Show that happened-before implies a smaller timestamp, and that the converse is false"
  - "Explain why a Lamport clock cannot detect concurrency, and what that rules it in and out of"
  - "Break ties by process id to turn the partial order into a total order, and say what that order is good for"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Ch. 9), Ordering Guarantees"
    url: https://dataintensive.net/
  - title: "Time, Clocks, and the Ordering of Events in a Distributed System (Lamport, 1978)"
    url: https://lamport.azurewebsites.net/pubs/time-clocks.pdf
resources:
  - title: "Distributed systems for fun and profit -- Time and order"
    url: https://book.mixu.net/distsys/time.html
    kind: guide
    note: "A readable walk through logical clocks, happened-before, and why physical time is the wrong tool for ordering."
---

The previous module ended on a warning: ordering events across nodes by a wall clock loses data,
because the two clocks that stamped the events never agree and the larger number is the faster clock,
not the later event. That leaves an obvious question. If you cannot use time to order events, what
can you use? Lamport's 1978 answer is the foundation the rest of this part stands on, and it begins
by throwing time away entirely. Do not measure *when* an event happened. Count *how many events came
before it* on a path that could have reached it. That count is a logical clock, and it needs no
synchronised time at all.

## Happened-before: the only order you can actually know

Start with what one node can honestly observe. Within a single process, events have an obvious order:
they happened one after another, and the process saw them do it. Across processes, the only thing a
node knows for certain is that a message it *sent* left before the message was *received* -- a reply
cannot precede its question. Everything else is inference. Lamport made this precise with the
**happened-before** relation, written with an arrow. Event `a` happened-before event `b`, `a -> b`,
when one of three things is true:

- `a` and `b` are in the same process and `a` came first, or
- `a` is the sending of a message and `b` is the receipt of that same message, or
- there is some `c` with `a -> c` and `c -> b` (the relation is transitive).

That is the whole definition, and the striking thing about it is what is missing: there is no clock in
it. Happened-before is about *potential causality* -- `a -> b` means `a` could have influenced `b`,
because there is a chain of same-process steps and messages that carries information from `a` to `b`.
If no such chain exists in either direction, the two events are **concurrent**, written `a || b`. They
did not influence each other, and crucially, *neither node can tell you which happened first in real
time*, because no information flowed between them. Concurrent does not mean simultaneous; it means
causally independent.

```mermaid
flowchart TB
  A["a -> b<br/>(same process, a first)"] --> HB[happened-before:<br/>a could have caused b]
  S["send(m) -> recv(m)"] --> HB
  T["a -> c and c -> b"] --> HB
  HB --> C{chain of steps or<br/>messages from a to b?}
  C -->|yes, one direction| ORD[one happened-before the other]
  C -->|no chain either way| CONC[a and b are concurrent:<br/>no node can order them]
```

## The clock, in three rules

A Lamport clock turns happened-before into a number. Every process keeps one integer counter, `L`,
starting at zero, and updates it by three rules that mirror the three ways an event relates to
another:

1. Before any event (local step or sending a message), increment: `L = L + 1`. The event takes the new
   value.
2. When sending a message, attach the current `L` to it.
3. When receiving a message carrying timestamp `m`, set `L = max(L, m) + 1` before timestamping the
   receive event.

Rule 3 is the entire trick. By taking the max of its own clock and the incoming one, a receiver pulls
its clock forward to be strictly past anything the sender had seen. That is how causality propagates
through the counter: the moment a message arrives, the receiver's clock is guaranteed larger than the
send's, and therefore larger than everything that happened-before the send.

The guarantee this buys is called the **clock condition**: if `a -> b`, then `L(a) < L(b)`. Read it
carefully, because its precise shape is the whole lesson. It is a one-way promise. Causality implies
a smaller number. It does not promise the reverse.

```python
# lamport.py -- the clock is three rules and one integer
def tick(L):          # a local event, or the act of sending
    return L + 1

def recv(L, m):       # receiving a message stamped m
    return max(L, m) + 1
```

```console runnable
$ mkdir -p /home/learner/lab/lamport && cd /home/learner/lab/lamport
$ cat > lamport.py <<'PY'
def tick(L):
    return L + 1

def recv(L, m):
    return max(L, m) + 1
PY
$ echo wrote lamport.py
wrote lamport.py
```

## Run it over three processes

Here is a scenario with just enough structure to show both the promise and its limit. Three
processes. `P1` does a local event `a`, then sends `m1` to `P2`. `P2` receives `m1`, does a local
event `b`, then sends `m2` to `P3`. `P3` does a local event `c` entirely on its own, then receives
`m2`. The driver plays these out and stamps each event:

```console runnable
$ cd /home/learner/lab/lamport
$ python3 -c "
> from lamport import tick, recv
> events = []
> # P1
> L1 = tick(0); events.append(('P1','a',L1))
> L1 = tick(L1); m1 = L1; events.append(('P1','send:m1',L1))
> # P2
> L2 = recv(0, m1); events.append(('P2','recv:m1',L2))
> L2 = tick(L2); events.append(('P2','b',L2))
> L2 = tick(L2); m2 = L2; events.append(('P2','send:m2',L2))
> # P3
> L3 = tick(0); events.append(('P3','c',L3))
> L3 = recv(L3, m2); events.append(('P3','recv:m2',L3))
> for proc,label,L in sorted(events, key=lambda e:(e[2], e[0])):
>     print(f'{L}  {proc:3} {label}')
> "
1  P1  a
1  P3  c
2  P1  send:m1
3  P2  recv:m1
4  P2  b
5  P2  send:m2
6  P3  recv:m2
```

Walk the numbers by hand so the rules stop being abstract. `P1`'s `a` is the first event anywhere, so
`L=1`. Sending `m1` makes it `L=2`, and that 2 rides on the message. `P2` receives `m1` with
`max(0, 2) + 1 = 3`, so its receive is stamped 3 -- already past the send, as rule 3 guarantees. `P2`'s
`b` is 4, and sending `m2` is 5. Meanwhile `P3`'s `c` happened on its own with `L=1`, and then `P3`
receives `m2` at `max(1, 5) + 1 = 6`. Sorted by timestamp, the total order is:

```
1  P1  a
1  P3  c
2  P1  send:m1
3  P2  recv:m1
4  P2  b
5  P2  send:m2
6  P3  recv:m2
```

Every causal edge is respected. `a` (1) is before `send:m1` (2) is before `recv:m1` (3) is before `b`
(4) is before `send:m2` (5) is before `recv:m2` (6). The message chain `P1 -> P2 -> P3` comes out in
order, which is exactly the clock condition doing its job: no reply ever carries a smaller number than
its question.

```mermaid
sequenceDiagram
  participant P1
  participant P2
  participant P3
  Note over P1,P3: numbers are Lamport timestamps
  Note over P1: a (L=1)
  P1->>P2: send m1 (L=2)
  Note over P2: recv m1 -> max(0,2)+1 = 3
  Note over P2: b (L=4)
  P2->>P3: send m2 (L=5)
  Note over P3: c (L=1), done independently
  Note over P3: recv m2 -> max(1,5)+1 = 6
```

## What the number cannot tell you

Now look at the two events both stamped `1`: `P1`'s `a` and `P3`'s `c`. They are concurrent -- no
message ever connected `P1` and `P3` before this point, so neither could have influenced the other,
and no node knows which happened first in wall-clock time. The clock gave them the same number, which
is honest enough: equal numbers, no claimed order.

But now look harder, at `c` (stamped 1) and `b` (stamped 4). `c` happened on `P3`, independently; `b`
happened on `P2` after receiving `m1`. There is no chain from `c` to `b` or from `b` to `c` -- they are
**concurrent**. And yet `L(c) = 1 < 4 = L(b)`. The timestamps put `c` firmly before `b`, and that
ordering is a fiction. Nothing says `c` came first; the clock just assigned it a smaller number
because fewer events preceded it on its own path.

This is the limit, and it is worth stating as bluntly as the slow-versus-dead truth from the networks
module: **`L(a) < L(b)` does not imply `a -> b`.** A smaller Lamport timestamp is consistent with
`a -> b`, *or* with `a || b`. Given only two Lamport numbers, you cannot tell a genuine
cause-and-effect from two unrelated events that happened to get different counts. The clock condition
runs one way only, and the missing direction is precisely the ability to **detect concurrency**.

```mermaid
flowchart TB
  START[you are handed L a and L b] --> Q{L a < L b ?}
  Q -->|yes| AMB["could be a -> b,<br/>could be a parallel b.<br/>cannot tell which"]
  Q -->|equal| CONC2["a and b are concurrent"]
  AMB --> LESSON[a Lamport clock orders,<br/>but never certifies causality]
```

Why does this matter? Because the whole reason you reached for a logical clock was to resolve
conflicts correctly, and resolving a conflict means knowing whether two writes were concurrent (keep
both, or merge) or causally ordered (the later one supersedes). A Lamport clock hands you a number
that looks like an answer and is not. It will happily tell you `b` is "after" `c` and let you discard
`c`, when the truth is they never saw each other and both should survive. That failure is exactly what
the next lesson's vector clocks exist to prevent.

## From partial order to total order, on purpose

So what *is* the Lamport total order good for, if it invents orderings between concurrent events? For
the large class of problems where you do not care whether the imposed order is "real", you only need
*some* order that every node will agree on and that never contradicts causality. That is a surprisingly
common need: a total-order broadcast, a replicated log where every replica must apply operations in
the same sequence, Lamport's own distributed mutual-exclusion algorithm where processes queue for a
lock by timestamp.

For those you need to break the ties -- two events with the same number -- deterministically, and the
standard move is to append the process id: order by `(L, process_id)`. Now every pair of distinct
events has a definite order, every node computes the same order, and it still never violates
happened-before, because the tie-break only ever decides between events that were concurrent anyway.
The partial order of causality is extended into a total order; the extension is arbitrary where
causality was silent, and that is allowed.

```console runnable
$ cd /home/learner/lab/lamport
$ python3 -c "
> from lamport import tick, recv
> # a=(P1,1), c=(P3,1) are concurrent and tie at L=1; break by process id
> pair = [('P1','a',1), ('P3','c',1)]
> for L,proc in sorted((L,proc) for proc,label,L in pair):
>     print(f'{L}  {proc}')
> "
1  P1
1  P3
```

The point to carry: a Lamport total order is a *decision*, not a discovery. It is the right tool when
any consistent order will do, and the wrong tool the moment you need to know whether two events were
truly independent.

```task
id: lamport-clock-condition
title: "Run a Lamport clock and find its blind spot"
goal: |
  Work in /home/learner/lab/lamport/check. The setup drops a `lamport.py` there with `tick(L)` and
  `recv(L, m)` exactly as in the lesson.

  Replay the three-process scenario: `P1` does `a` then sends `m1`; `P2` receives `m1`, does `b`, then
  sends `m2`; `P3` does `c` independently then receives `m2`. Stamp every event with its Lamport
  timestamp, then establish two things and record them as evidence.

  1. The clock condition held: for the one message chain you can check directly, every receive carries
     a strictly larger timestamp than its matching send (`recv:m1` > `send:m1`, and `recv:m2` >
     `send:m2`). Record the event `lamport` with a flag `cond` set to `yes` when both receives are
     strictly larger than their sends.

  2. The blind spot is real: find the pair `c` and `b`, which are concurrent (no message chain links
     them in either direction), and confirm that despite being concurrent their timestamps are ordered
     (`L(c)` is not equal to `L(b)`). Record the event `lamport_limit` with a flag `concurrent_ordered`
     set to `yes` when two concurrent events came out with different, i.e. ordered, timestamps.

  Assert the invariants: causality always produces a larger number, yet an ordering appears between two
  events that had no causal link. The exact numbers are just where this scenario fell.
folder: /home/learner/lab/lamport/check
setup: |
  mkdir -p /home/learner/lab/lamport/check
  cd /home/learner/lab/lamport/check
  : > /tmp/evidence.jsonl
  cat > lamport.py <<'PY'
  def tick(L):
      return L + 1
  def recv(L, m):
      return max(L, m) + 1
  PY
hints:
  - "Keep each process's clock in its own variable; `recv(L, m)` is the only place the incoming timestamp matters."
  - "The send timestamp `m1` is the value of `P1`'s clock at the moment it sends; carry it into `P2`'s `recv`."
  - "`c` and `b` are concurrent because no message runs from `P3`'s `c` to `P2`'s `b` or back; their Lamport numbers (1 and 4) differ anyway, which is the whole point."
  - "cap lamport cond=<yes|no>; cap lamport_limit concurrent_ordered=<yes|no>."
checks:
  - name: "the clock condition held across both messages"
    run: assert-evidence lamport --where cond=yes && echo ok
    expect: ok
  - name: "two concurrent events still came out ordered"
    run: assert-evidence lamport_limit --where concurrent_ordered=yes && echo ok
    expect: ok
solution: |
  cd /home/learner/lab/lamport/check
  python3 -c "
  from lamport import tick, recv
  import subprocess
  L1 = tick(0); a = L1
  L1 = tick(L1); send_m1 = L1
  L2 = recv(0, send_m1); recv_m1 = L2
  L2 = tick(L2); b = L2
  L2 = tick(L2); send_m2 = L2
  L3 = tick(0); c = L3
  L3 = recv(L3, send_m2); recv_m2 = L3
  cond = (recv_m1 > send_m1) and (recv_m2 > send_m2)
  subprocess.run(['cap','lamport','cond=' + ('yes' if cond else 'no')])
  concurrent_ordered = (c != b)
  subprocess.run(['cap','lamport_limit','concurrent_ordered=' + ('yes' if concurrent_ordered else 'no')])
  "
```

A Lamport clock is the smallest possible logical clock: one integer, three rules, and a single
one-way promise that causality never gets a larger number than its effect. That promise is enough to
build a total order every node agrees on, which is why it underpins ordered broadcast and
timestamp-based mutual exclusion. What it cannot do is tell concurrency apart from causality, because
the promise runs only one way -- and conflict resolution lives entirely in the direction it does not
go. The next lesson pays more to close that gap: one counter per process instead of one counter total,
which turns the one-way promise into a two-way one and lets you detect concurrency exactly.

```quiz
id: lam-happens-before
question: "In Lamport's model, what does `a -> b` (a happened-before b) actually assert?"
options:
  - text: "That there is a chain of same-process steps and messages carrying information from a to b, so a could have causally influenced b"
    correct: true
  - text: "That a occurred at an earlier wall-clock time than b, on synchronised clocks"
    correct: false
  - text: "That a and b occurred in the same process, one immediately after the other"
    correct: false
  - text: "That a and b are concurrent and a node may order them arbitrarily"
    correct: false
explain: "Happened-before is potential causality, defined without any clock: a -> b when a and b are in the same process with a first, or a sends a message that b receives, or there is a transitive chain of such links. It says information could have flowed from a to b, so a might have influenced it. When no chain exists in either direction the events are concurrent -- causally independent, and unorderable in real time because nothing passed between them."
```

```quiz
id: lam-rule-three
question: "A process with clock L=4 receives a message stamped m=9. What is the timestamp of the receive event, and why that rule?"
options:
  - text: "10, from max(4, 9) + 1: taking the max pulls the clock past everything the sender had seen, so the receive is guaranteed larger than the send and preserves causality"
    correct: true
  - text: "5, from 4 + 1: a receive is just another local event and ignores the incoming timestamp"
    correct: false
  - text: "9, the incoming timestamp, since the receiver adopts the sender's clock exactly"
    correct: false
  - text: "13, from 4 + 9: timestamps add so the clock reflects total work done"
    correct: false
explain: "Rule 3 sets L = max(L, m) + 1. The max jumps the receiver's clock to at least the sender's value, and the +1 makes the receive strictly larger than the send it is responding to. That is precisely what guarantees the clock condition: a message's receipt always carries a bigger number than its sending, so causality is never assigned a smaller timestamp than its effect."
```

```quiz
id: lam-converse
question: "You are handed two Lamport timestamps and see L(a) = 3 < 7 = L(b). What can you conclude about the relationship between a and b?"
options:
  - text: "Nothing definite: a -> b is possible, but so is a || b (concurrent). A smaller timestamp is consistent with causality or with pure coincidence"
    correct: true
  - text: "a definitely happened-before b, because a smaller Lamport timestamp means an earlier cause"
    correct: false
  - text: "a and b are definitely concurrent, since their timestamps differ"
    correct: false
  - text: "b definitely happened-before a, because the larger number is the later event"
    correct: false
explain: "The clock condition is one-way: a -> b implies L(a) < L(b), but not the reverse. A smaller number can mean a genuinely caused b, or it can mean the two events were concurrent and simply accumulated different counts on their separate paths. Given only the numbers you cannot tell which, so a Lamport clock can never detect concurrency -- the exact gap vector clocks close."
```

```quiz
id: lam-total-order
question: "Lamport clocks are used to build a total-order broadcast where every replica applies operations in the same sequence. Why is it acceptable that the order between concurrent operations is essentially arbitrary?"
options:
  - text: "Because the application only needs every node to agree on one order that never contradicts causality; where two operations were concurrent, any consistent tie-break (such as by process id) is correct by definition"
    correct: true
  - text: "Because concurrent operations never actually occur in a real system, so the tie-break is never used"
    correct: false
  - text: "Because the arbitrary order is later corrected once the wall clocks resynchronise"
    correct: false
  - text: "Because applying operations in the wrong order is harmless and replicas reconcile automatically"
    correct: false
explain: "Total-order broadcast needs a single sequence all replicas agree on, consistent with happened-before. Causality already fixes the order of any two operations that were causally related; between concurrent operations there is no real order to get wrong, so breaking ties deterministically by (L, process_id) gives every node the same total order without ever violating causality. The arbitrariness is confined to pairs that were independent anyway."
```

```mistakes
- mistake: "Reading a smaller Lamport timestamp as proof that one event happened-before another"
  fix: "The clock condition runs one way: a -> b implies L(a) < L(b), never the reverse. A smaller number is equally consistent with the events being concurrent. If you need to know whether two events were causally related, a Lamport clock cannot tell you; use a vector clock."
- mistake: "Using Lamport timestamps to decide which of two concurrent writes to discard"
  fix: "Lamport clocks cannot detect concurrency, so they will impose an order on two independent writes and let you drop one that should have been kept. Conflict resolution needs concurrency detection, which is the two-way guarantee a vector clock gives and a Lamport clock does not."
- mistake: "Forgetting the max in rule 3 and just incrementing on receive"
  fix: "Without L = max(L, m) + 1, a receiver whose clock is behind the sender stamps the receive with a smaller number than the send, breaking the clock condition and the only guarantee the scheme has. The max is what propagates causality through the counter."
- mistake: "Expecting the Lamport total order to reflect real wall-clock time"
  fix: "The numbers count events on causal paths, not seconds. Two events stamped 1 and 4 may have happened in the opposite real-time order. The order is a consistent fiction, useful when any agreed order will do, and meaningless as a record of when things actually occurred."
```
