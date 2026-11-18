---
id: event-sourcing-and-cqrs
title: "Event sourcing and CQRS"
summary: "Change data capture extracts events from a database that stores current state, so the mutable rows are primary and the events are a byproduct. Event sourcing flips that: the immutable log of events is the system of record, and current state is a byproduct you fold out of it on demand. CQRS -- Command Query Responsibility Segregation -- is the architecture that falls out, where the write side appends events and the read side serves queries from separate materialized views built by projecting those events. This lesson builds a tiny event-sourced account where every deposit and withdrawal is an immutable event, current balance is a fold, a command validates against that fold before appending, and a separate read model lags the write side and then catches up -- so you feel the eventual consistency CQRS buys and pays for. Then it weighs the real costs: events are forever, so schema evolution, deletion and replay all become things you design for."
minutes: 36
objectives:
  - "Define event sourcing as storing an immutable log of events as the system of record, with current state derived as a fold"
  - "Distinguish event sourcing from change data capture: events-as-primary vs state-as-primary, domain events vs row diffs"
  - "Explain CQRS: a write side that appends events and a read side that serves separate projections of them"
  - "Reproduce the eventual consistency between the command side and a read model, and show it converge"
  - "Reconstruct a past state by folding events up to a point, and weigh the costs: schema evolution, deletion, and replay/snapshots"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Event Sourcing and Command Query Responsibility Segregation (Chapters 11-12)"
    url: https://dataintensive.net/
  - title: "Martin Fowler: Event Sourcing"
    url: https://martinfowler.com/eaaDev/EventSourcing.html
resources:
  - title: "Martin Fowler: CQRS"
    url: https://martinfowler.com/bliki/CQRS.html
    kind: article
---

The previous two lessons kept current state in a database and treated the change log as something you
*extract* from it. The rows were primary; the event stream was derived. Event sourcing asks what happens
if you turn that completely around: **what if the log of events is the only thing you store, and current
state is what you compute from it?**

In an ordinary system, when a customer withdraws money you run `UPDATE accounts SET balance = balance -
70`. The old balance is gone -- overwritten, unrecoverable. The database holds *what is true now* and
nothing about how it got there. In an event-sourced system you never overwrite. You append an immutable
fact: `Withdrew 70`. The balance is not stored at all; it is a **fold over the events** -- sum the
deposits, subtract the withdrawals -- computed whenever you need it. The event log is the system of
record, and current state is a disposable projection of it, exactly like the materialized view of the
last lesson, except now there is no underlying table the events were captured from. The events *are* the
database.

```mermaid
flowchart TB
  subgraph Ordinary["Ordinary: state is primary"]
    U["UPDATE balance = balance - 70"] --> R[(row holds balance = 80<br/>old value overwritten, gone)]
  end
  subgraph EventSourced["Event-sourced: the log is primary"]
    D1[Deposited 100] --> L[(append-only event log)]
    D2[Deposited 50] --> L
    W1[Withdrew 70] --> L
    L -->|fold on demand| B["balance = 80"]
  end
```

This is not merely change data capture with the serial numbers filed off. The difference is which thing
is the source of truth. CDC has a database of mutable current state and produces events as a *byproduct*
of changes to it -- the events are row-level diffs the WAL happened to record. Event sourcing has a log
of events as the *primary* store and produces current state as the byproduct -- and the events are
**domain events**, meaningful facts in the language of the business (`ItemAddedToCart`,
`OrderShipped`, `Withdrew`), not `UPDATE row 4817, column 3`. CDC answers "what rows changed?"; event
sourcing answers "what happened, and why?" One is a replication mechanism; the other is a way of
modelling the domain where history is the data.

## The write side: a command validated against a fold

Build an event-sourced account on the host node. The event store is an append-only log; every line is
an immutable fact. The helper folds the log into a balance, and because it can fold *up to* any point,
it can also tell you what the balance was at any moment in the past.

```console runnable
$ mkdir -p /home/learner/lab/es && cd /home/learner/lab/es
$ cat > account.py <<'PY'
import json, os
LOG = "events.log"

def events(upto=None):
    out = []
    if os.path.exists(LOG):
        for line in open(LOG):
            line = line.strip()
            if not line:
                continue
            e = json.loads(line)
            if upto is not None and e["seq"] > upto:
                continue
            out.append(e)
    return out

def balance(upto=None):
    b = 0
    for e in events(upto):
        if e["type"] == "deposited":
            b += e["amount"]
        elif e["type"] == "withdrew":
            b -= e["amount"]
    return b

def append(ev):
    ev["seq"] = (events()[-1]["seq"] + 1) if events() else 1
    with open(LOG, "a") as f:
        f.write(json.dumps(ev) + "\n")
    return ev
PY
$ echo wrote account.py
wrote account.py
```

A **command** is a request to change something: "withdraw 70". The write side handles a command by
folding the current state out of the log, validating the command against it, and -- only if it is valid
-- appending a new event. The command is not itself stored; the *event it produces* is. Write the
command handler:

```console runnable
$ cd /home/learner/lab/es && cat > cmd.py <<'PY'
import sys, account
op, amount = sys.argv[1], int(sys.argv[2])
if op == "deposit":
    e = account.append({"type": "deposited", "amount": amount})
    print(f"seq {e['seq']}: deposited {amount}; balance now {account.balance()}")
elif op == "withdraw":
    if account.balance() >= amount:
        e = account.append({"type": "withdrew", "amount": amount})
        print(f"seq {e['seq']}: withdrew {amount}; balance now {account.balance()}")
    else:
        print(f"REJECTED: withdraw {amount} exceeds balance {account.balance()}")
PY
$ echo wrote cmd.py
wrote cmd.py
```

Open the account with two deposits, then try to overdraw it. Watch the overdraft get rejected by
validating against the folded state, with no event appended:

```console runnable
$ cd /home/learner/lab/es
$ python3 cmd.py deposit 100
seq 1: deposited 100; balance now 100
$ python3 cmd.py deposit 50
seq 2: deposited 50; balance now 150
$ python3 cmd.py withdraw 999
REJECTED: withdraw 999 exceeds balance 150
```

The log holds two facts and the overdraft left no trace, because the command handler folded the balance
(150), found 999 too large, and refused to append. A valid withdrawal does append:

```console runnable
$ cd /home/learner/lab/es && python3 cmd.py withdraw 70
seq 3: withdrew 70; balance now 80
$ cat events.log
{"type": "deposited", "amount": 100, "seq": 1}
{"type": "deposited", "amount": 50, "seq": 2}
{"type": "withdrew", "amount": 70, "seq": 3}
```

Three events now -- two deposits and a withdrawal -- and the balance folds to 80. Nothing was ever
overwritten. The entire history of the account is sitting in the log, which is the first thing event
sourcing buys you: a perfect, append-only audit trail that is not a separate feature you remembered to
add but the storage model itself.

## The read side: CQRS and the lag you can feel

Folding the whole log on every read is fine for one account and hopeless for a dashboard that lists a
million balances. So the read side does not fold on demand; it keeps **materialized views** -- the same
idea as the previous lesson -- that a projector updates by consuming events. This split has a name:
**Command Query Responsibility Segregation**, CQRS. Commands go to the write side and append events;
queries go to the read side and are served from projections. The two sides are different code, often
different data stores, scaled independently.

```mermaid
flowchart LR
  Cmd["command<br/>(withdraw 70)"] --> WS[write side]
  WS -->|append event| ES[(event log)]
  ES -->|project| RM1[(balance view)]
  ES -->|project| RM2[(statement view)]
  Query["query<br/>(what is the balance?)"] --> RS[read side]
  RS --> RM1
```

Build the read model as a stored projection -- a file holding the balance and the offset it reflects:

```console runnable
$ cd /home/learner/lab/es && cat > project.py <<'PY'
import json, account
evs = account.events()
off = evs[-1]["seq"] if evs else 0
json.dump({"balance": account.balance(), "offset": off}, open("balance_view.json", "w"))
print(f"read model refreshed: balance {account.balance()} at offset {off}")
PY
$ python3 project.py && cat balance_view.json; echo
read model refreshed: balance 80 at offset 3
{"balance": 80, "offset": 3}
```

The read model says 80 at offset 3 -- it agrees with the write side. Now feel the catch of CQRS. Issue
another command, and *do not* refresh the projection, the way a real projector running asynchronously
would not have caught up yet:

```console runnable
$ cd /home/learner/lab/es && python3 cmd.py deposit 200
seq 4: deposited 200; balance now 280
$ cat balance_view.json; echo
{"balance": 80, "offset": 3}
```

The write side now knows the balance is 280 -- the event is in the log. But the read model still says
**80**, because the projector has not run. For this window, a query served from the read side returns a
stale answer, and this is not a bug: it is the defining property of CQRS. The command side and the query
side are **eventually consistent**, and in the gap between an accepted command and the projection
catching up, the read model is behind. A user who makes a deposit and immediately refreshes their balance
can see the old number -- the "read your own writes" problem that every CQRS system has to decide how to
handle (route that user's reads to the write side, or wait for the projection to catch their event).

Run the projector and the read model converges:

```console runnable
$ cd /home/learner/lab/es && python3 project.py && cat balance_view.json; echo
read model refreshed: balance 280 at offset 4
{"balance": 280, "offset": 4}
```

Now both sides say 280. The lag was real, bounded, and it closed. That trade -- a read side that can be
stale for a moment, in exchange for read and write sides you can shape and scale independently -- is the
whole of CQRS. It is worth it when reads and writes have genuinely different shapes and loads, and it is
pure overhead when they do not, which is why CQRS is a tool for specific pressures, not a default.

## Time travel, and why history is the point

Because the log is every fact in order, you can reconstruct the state at any past moment by folding only
the events up to that point. Ask what the balance was after the first two events, before the withdrawal:

```console runnable
$ cd /home/learner/lab/es
$ python3 -c "import account; print('now:', account.balance()); print('as of seq 2:', account.balance(upto=2))"
now: 280
as of seq 2: 150
```

Now it is 280; as of sequence 2 it was 150. No ordinary `UPDATE`-based system can answer that question,
because it threw the old values away. Event sourcing can answer it for free, because it never threw
anything away. This is what people mean when they say the log *is* the data: debugging ("how did this
account reach this state?"), audit ("prove this balance"), retroactive correction ("we miscounted event
9; replay with the fix"), and building a brand-new read model next year from events recorded today are
all the same operation -- fold the events -- applied with a different endpoint or a different projection.

## What it costs

Event sourcing is not free, and the costs are the mirror image of the benefits.

**Events are immutable and forever, so schema evolution is a permanent obligation.** You will change the
shape of your events over the years, but the old ones are still in the log and you must still be able to
read them. There is no migration that rewrites history; code that folds the log has to understand every
version of every event it ever emitted (often via *upcasting* -- transforming an old event shape into the
current one as it is read). You design events to be forgiving and you version them from day one.

**You cannot edit or delete a fact, which collides with the real world.** A mistake is not fixed by
changing an event; it is fixed by appending a *compensating* event (`Withdrew 70` was wrong, so append
`Deposited 70` with a correcting note). And a legal "delete my data" request against an immutable log is
genuinely hard -- the common answer is crypto-shredding (encrypt per-subject data and throw away the key,
so the event remains but is unreadable), because you cannot excise the record itself without breaking the
log.

**Replaying from the beginning gets slower as history grows.** Folding a ten-year account on every read
is absurd, so real systems take periodic **snapshots** -- a stored fold as of some offset -- and replay
only the events after the latest snapshot. The snapshot is itself a derived, disposable artifact; it is
an optimization over "fold everything", not a second source of truth.

**Eventual consistency is now your application's problem**, as the lag above showed. And the whole thing
is more machinery than a CRUD table. For a domain where history, audit and multiple read shapes are
central -- finance, orders, anything regulated -- it pays for itself. For a settings page, it is a
baroque way to store a row. Reach for it when the history is the point, not because the log is elegant.

```console runnable
$ rm -rf /home/learner/lab/es
```

Event sourcing stores the facts and derives the state; CQRS serves reads from projections of those facts
while commands append new ones. Together they are the furthest expression of this whole part's theme --
the log is the source of truth and everything else is a view you can rebuild -- and they hand you an
audit trail, time travel and independent read models in exchange for eventual consistency, permanent
schema obligations, and the problem of deleting something from a log that is designed never to forget.

```quiz
id: es-vs-cdc
question: "How does event sourcing differ from change data capture, beyond both involving a log of changes?"
options:
  - text: "In CDC the mutable current-state database is the source of truth and events are a byproduct of row changes; in event sourcing the immutable event log is the source of truth and current state is the byproduct, and the events are domain-meaningful facts rather than row diffs"
    correct: true
  - text: "They are the same thing; event sourcing is just the name used when the database is PostgreSQL"
    correct: false
  - text: "CDC stores events forever while event sourcing discards them after projecting"
    correct: false
  - text: "Event sourcing requires a message bus while CDC does not"
    correct: false
explain: "The distinction is which store is primary. CDC sits on top of a normal database that holds current state and overwrites it; it extracts the WAL/binlog as an event stream, so the events are derived row-level diffs. Event sourcing has no underlying current-state table -- the append-only log of domain events is the system of record, and current state is computed by folding it. The events are facts in the language of the domain (Withdrew, OrderShipped), carrying intent that a row diff does not. One is a replication technique; the other is a storage and modelling choice."
```

```quiz
id: es-command-fold
question: "In the event-sourced account, how does the write side reject an overdraft, given that it never stores the current balance?"
options:
  - text: "It folds the current balance out of the event log, validates the command against that folded value, and only appends a new event if the command is valid -- so no event is written for the rejected overdraft"
    correct: true
  - text: "It reads a balance column that is kept alongside the log and updated on every command"
    correct: false
  - text: "It appends the withdrawal event first, then deletes it when validation fails"
    correct: false
  - text: "It cannot reject overdrafts; event-sourced systems accept every command"
    correct: false
explain: "Current state is not stored, so the command handler reconstructs it by folding the log (sum deposits minus withdrawals), checks the command against that state, and appends the resulting event only when the command is valid. The rejected overdraft leaves no trace because nothing was appended -- the log contains facts that happened, and the overdraft did not. This is the general shape of an event-sourced write: load state by folding (or from a snapshot plus recent events), decide, then append."
```

```quiz
id: es-cqrs-lag
question: "A user deposits money (an accepted command) and immediately queries their balance from the CQRS read model, which still shows the old amount. What is going on?"
options:
  - text: "The command side has appended the event, but the read-side projection has not yet consumed it, so the two sides are eventually consistent and the read model is briefly stale -- expected behaviour, not a bug"
    correct: true
  - text: "The deposit command failed silently and must be retried"
    correct: false
  - text: "The read model is corrupted and must be rebuilt from the log"
    correct: false
  - text: "CQRS guarantees the read model is updated inside the command, so this cannot happen"
    correct: false
explain: "CQRS deliberately separates the write side (append events) from the read side (serve projections), and the projector consumes events asynchronously. Between an accepted command and the projection catching up, a query can return a stale answer -- the command and query sides are eventually consistent. This 'read your own writes' gap is inherent to the architecture; systems handle it by routing a user's immediate reads to the write side, or by waiting until the projection has consumed the user's event before answering. It is the price paid for independently scalable, independently shaped read and write sides."
```

```quiz
id: es-costs
question: "Which of these is a genuine, inherent cost of event sourcing that you must design for?"
options:
  - text: "Events are immutable and kept forever, so schema evolution is permanent (old event versions must still be readable), deletion is hard (you append compensating events or crypto-shred), and long replays need periodic snapshots"
    correct: true
  - text: "You can never reconstruct a past state, because only the latest event is kept"
    correct: false
  - text: "Current state cannot be queried quickly, because it must always be folded from the full log with no shortcuts allowed"
    correct: false
  - text: "Event-sourced systems cannot have an audit trail, since events are overwritten"
    correct: false
explain: "The costs are the flip side of never overwriting. Because old events live forever, your folding code must understand every historical event shape (often via upcasting), and you version events from the start. You cannot edit or erase a fact, so corrections are compensating events and legal deletion typically means crypto-shredding. And replaying all of history is slow, so you store snapshots and replay only events after the latest one. Past-state reconstruction and the audit trail are benefits, not costs, and current-state reads are made fast precisely by the materialized views (snapshots and projections) that CQRS provides."
```

```mistakes
- mistake: "Treating event sourcing as just CDC with domain names on the events"
  fix: "They differ in which store is authoritative. CDC derives events from a mutable current-state database; event sourcing makes the event log the system of record and derives current state from it. Choosing event sourcing means there is no current-state table to fall back on -- state is always a fold or a snapshot -- and the events carry domain intent, not row diffs. Pick it for its modelling benefits, not as a drop-in for CDC."
- mistake: "Storing current state as the source of truth and the events as a secondary audit log"
  fix: "If the balance column is authoritative and the events are a side log, you have a normal database with extra writes, and the two will drift under failure just like a dual write. In event sourcing the log is the only source of truth; current state is derived. If you need a stored balance for speed, make it a snapshot or projection that is rebuilt from the log, never an independently-maintained truth."
- mistake: "Expecting the CQRS read model to reflect a command the instant it is accepted"
  fix: "The read side consumes events asynchronously, so there is a window where an accepted command is not yet in the projection and queries return stale data. Design for it: track the offset the user's event landed at and either wait for the projection to pass it before answering, or serve that user's immediate reads from the write side. Do not assume read-your-writes for free."
- mistake: "Changing the shape of events and assuming old ones can be migrated or ignored"
  fix: "The old events are the data and they are immutable; there is no migration that rewrites history. Your folding code must read every version it ever wrote, typically by upcasting old shapes to the current one on read. Version events from day one and keep them tolerant, because you will be reading today's events in ten years."
- mistake: "Folding the entire log on every read and letting replay time grow without bound"
  fix: "Replaying years of events per read does not scale. Take periodic snapshots -- a stored fold as of some offset -- and reconstruct current state by loading the latest snapshot and replaying only the events after it. The snapshot is a disposable optimization derived from the log, not a second source of truth, so a bad snapshot is fixed by rebuilding it from the events."
```

## Practice

```task
id: es-command-read-model-and-history
title: "Validate a command, feel the read-model lag, and reconstruct the past"
goal: |
  Work in `/home/learner/lab/es`, which the setup has created with `account.py` (an event store that
  folds `events.log` into a balance and can fold up to any `seq`), `cmd.py` (a command handler:
  `python3 cmd.py deposit N` / `python3 cmd.py withdraw N`, which validates a withdrawal against the
  folded balance and only appends an event if it is valid), and `project.py` (refreshes a read model
  `balance_view.json` holding `{"balance": B, "offset": O}`). The log already holds two deposits --
  `100` then `50` (seq 1 and 2) -- and the read model has been refreshed to balance `150` at offset `2`.
  The setup also truncated `/tmp/evidence.jsonl`.

  1. Try to withdraw `999`. It must be rejected and append nothing. Capture the number of events in the
     log afterwards as `cap write events_after_overdraft=<N>` (count the lines of `events.log`).
  2. Withdraw `70` (valid). Capture the true balance folded from the log as `cap write true_balance=<N>`,
     and the balance the read model *still* shows (do not refresh it yet) as `cap read stale_balance=<N>`.
     They must differ -- that is the CQRS lag.
  3. Run `python3 project.py`, then capture the read model's balance as `cap read converged_balance=<N>`.
     It must now equal the true balance.
  4. Fold the log up to seq 2 and capture the historical balance as `cap history balance_as_of_2=<N>`.

  Use the scripts as given; do not edit them.
folder: /home/learner/lab/es
hints:
  - "Run everything from inside `/home/learner/lab/es`; the scripts use relative paths."
  - "Count events with `wc -l < events.log`; read the view's balance with `python3 -c 'import json;print(json.load(open(\"balance_view.json\"))[\"balance\"])'`."
  - "The true (write-side) balance is `python3 -c 'import account;print(account.balance())'`; a past balance is `account.balance(upto=2)`."
  - "`cap write true_balance=$B` writes one JSON line; `assert-evidence write --where true_balance=80` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  rm -rf /home/learner/lab/es
  mkdir -p /home/learner/lab/es
  cat > /home/learner/lab/es/account.py <<'PY'
  import json, os
  LOG = "events.log"

  def events(upto=None):
      out = []
      if os.path.exists(LOG):
          for line in open(LOG):
              line = line.strip()
              if not line:
                  continue
              e = json.loads(line)
              if upto is not None and e["seq"] > upto:
                  continue
              out.append(e)
      return out

  def balance(upto=None):
      b = 0
      for e in events(upto):
          if e["type"] == "deposited":
              b += e["amount"]
          elif e["type"] == "withdrew":
              b -= e["amount"]
      return b

  def append(ev):
      ev["seq"] = (events()[-1]["seq"] + 1) if events() else 1
      with open(LOG, "a") as f:
          f.write(json.dumps(ev) + "\n")
      return ev
  PY
  cat > /home/learner/lab/es/cmd.py <<'PY'
  import sys, account
  op, amount = sys.argv[1], int(sys.argv[2])
  if op == "deposit":
      e = account.append({"type": "deposited", "amount": amount})
      print(f"seq {e['seq']}: deposited {amount}; balance now {account.balance()}")
  elif op == "withdraw":
      if account.balance() >= amount:
          e = account.append({"type": "withdrew", "amount": amount})
          print(f"seq {e['seq']}: withdrew {amount}; balance now {account.balance()}")
      else:
          print(f"REJECTED: withdraw {amount} exceeds balance {account.balance()}")
  PY
  cat > /home/learner/lab/es/project.py <<'PY'
  import json, account
  evs = account.events()
  off = evs[-1]["seq"] if evs else 0
  json.dump({"balance": account.balance(), "offset": off}, open("balance_view.json", "w"))
  print(f"read model refreshed: balance {account.balance()} at offset {off}")
  PY
  cd /home/learner/lab/es
  python3 cmd.py deposit 100 >/dev/null
  python3 cmd.py deposit 50 >/dev/null
  python3 project.py >/dev/null
checks:
  - name: "the overdraft was rejected and appended nothing (two events remain)"
    run: assert-evidence write --where events_after_overdraft=2 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "after the valid withdrawal the write side folds to 80"
    run: assert-evidence write --where true_balance=80 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the un-refreshed read model still showed the stale 150"
    run: assert-evidence read --where stale_balance=150 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "after projecting, the read model converged to 80"
    run: assert-evidence read --where converged_balance=80 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "folding up to seq 2 reconstructs the historical balance 150"
    run: assert-evidence history --where balance_as_of_2=150 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/es
  python3 cmd.py withdraw 999
  cap write events_after_overdraft=$(wc -l < events.log | tr -d ' ')
  python3 cmd.py withdraw 70
  cap write true_balance=$(python3 -c 'import account;print(account.balance())')
  cap read stale_balance=$(python3 -c 'import json;print(json.load(open("balance_view.json"))["balance"])')
  python3 project.py
  cap read converged_balance=$(python3 -c 'import json;print(json.load(open("balance_view.json"))["balance"])')
  cap history balance_as_of_2=$(python3 -c 'import account;print(account.balance(upto=2))')
```
