---
id: materialized-views-from-a-log
title: "Materialized views from a log"
summary: "A materialized view is a precomputed answer -- a read-optimised shape of the data that you store rather than recompute on every query. The insight of this part is that a materialized view is exactly a fold over a log of changes: you start from empty, apply each change in order, and what you are left with is the view. That makes the log the source of truth and the view a disposable cache you can throw away and rebuild at any time, and it lets one log feed many different views. This lesson builds an append-only change log and a projector that folds it into a key-value view, keeps the view current incrementally by tracking an offset, builds a second unrelated view from the same log, and then deletes the view and rebuilds it from the log to prove the view is nothing but a function of the log."
minutes: 32
objectives:
  - "Define a materialized view as a stored, precomputed result, and contrast it with a view computed on read"
  - "Express a materialized view as a fold (left reduction) over an ordered log of change events"
  - "Maintain a view incrementally by tracking a consumed offset, so each change is applied exactly once"
  - "Build more than one view from a single log, and explain why the log being the source of truth makes this safe"
  - "Rebuild a view from scratch by replaying the log, and say why that makes the view disposable"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Databases and Streams, Deriving current state from the event log (Chapters 11-12)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Materialized Views"
    url: https://www.postgresql.org/docs/17/rules-materializedviews.html
resources:
  - title: "Martin Kleppmann: Turning the database inside out"
    url: https://www.confluent.io/blog/turning-the-database-inside-out-with-apache-samza/
    kind: article
---

A regular database view is a saved query. When you select from it, the database runs the underlying
query right then and hands you the answer. It is always current, because it is recomputed every time,
and that is also its problem: if the query is expensive -- a join across three big tables, a group-by
over a billion rows -- you pay that cost on every read.

A **materialized view** stores the answer instead of recomputing it. The result sits on disk in a
read-optimised shape, so reads are cheap, and the cost moves to keeping it up to date when the
underlying data changes. PostgreSQL has them as a built-in feature, where `REFRESH MATERIALIZED VIEW`
recomputes the whole thing from scratch. That full refresh is simple and often too slow: re-running the
heavy query to pick up a handful of new rows is wasteful, and while it runs the view is either locked or
serving stale data.

The previous lesson gave us a different way to think about where a view comes from. We have an ordered
log of changes -- the CDC stream, or any append-only log of events. A materialized view is what you get
when you **fold** that log: start from an empty accumulator and apply each change in order. The view is
the accumulator after the last change. That reframing is the whole module, so sit with it:

> A materialized view is a left fold over a log of changes. The log is the source of truth; the view is
> a function of the log.

```mermaid
flowchart LR
  E[empty] -->|change 1| V1[state 1]
  V1 -->|change 2| V2[state 2]
  V2 -->|change 3| V3[state 3]
  V3 -->|...| VN[current view]
```

Two consequences fall out immediately, and they are the reason this is worth building. First, the view
is **disposable**: because it is purely a function of the log, you can delete it and rebuild it by
replaying the log from the start, and you will get the identical view. A corrupted index, a bug in the
projection logic, a schema change in the read model -- all are fixed by throwing the view away and
rebuilding. Second, one log can feed **many views**: the log does not know or care how many folds are
reading it, so you can derive a key-value cache, a search index and an analytics rollup from the same
stream, each a different fold, each independently rebuildable.

## A log, and a fold over it

Work on the host node. Build an append-only change log where each line is one event -- a `set` of a
product's price, or a `del` of a discontinued product -- numbered with a sequence number so consumers
can track their position.

```console runnable
$ mkdir -p /home/learner/lab/mv && cd /home/learner/lab/mv
$ cat > events.log <<'LOG'
{"seq": 1, "op": "set", "key": "widget", "price": 500}
{"seq": 2, "op": "set", "key": "gadget", "price": 900}
{"seq": 3, "op": "set", "key": "widget", "price": 450}
{"seq": 4, "op": "del", "key": "gadget"}
LOG
$ cat events.log
{"seq": 1, "op": "set", "key": "widget", "price": 500}
{"seq": 2, "op": "set", "key": "gadget", "price": 900}
{"seq": 3, "op": "set", "key": "widget", "price": 450}
{"seq": 4, "op": "del", "key": "gadget"}
```

This is the source of truth: four facts, in order. Widget was priced at 500, then gadget at 900, then
widget dropped to 450, then gadget was discontinued. Now write the projector -- the fold. It reads the
log, applies each event it has not already consumed to a stored view, and records how far it has got in
an offset file. Everything that makes incremental maintenance correct lives in the `seq <= off` skip:

```console runnable
$ cat > project.py <<'PY'
import json, os
LOG, VIEW, OFF = "events.log", "prices.json", "offset"
view = json.load(open(VIEW)) if os.path.exists(VIEW) else {}
off = int(open(OFF).read()) if os.path.exists(OFF) else 0
applied, last = 0, off
for line in open(LOG):
    line = line.strip()
    if not line:
        continue
    e = json.loads(line)
    if e["seq"] <= off:          # already folded in a previous run
        continue
    if e["op"] == "set":
        view[e["key"]] = e["price"]
    elif e["op"] == "del":
        view.pop(e["key"], None)
    last = e["seq"]
    applied += 1
json.dump(view, open(VIEW, "w"), sort_keys=True)
open(OFF, "w").write(str(last))
print(f"applied {applied} event(s), offset now {last}, view has {len(view)} key(s)")
PY
$ echo wrote project.py
wrote project.py
```

Run it once. It starts from an empty view and offset 0, folds all four events, and leaves the view and
the offset on disk:

```console runnable
$ cd /home/learner/lab/mv && python3 project.py
applied 0 event(s), offset now 4, view has 1 key(s)
$ cat prices.json; echo; cat offset; echo
{"widget": 450}
4
```

The view holds `{"widget": 450}` and the offset is `4`. Gadget is absent -- the `del` removed it -- and
widget shows its latest price, not its first, because the fold applied the events in order and the later
`set` won. The view is the accumulated result of replaying history, exactly as the diagram said.

## Keeping it current, cheaply

The reason to track the offset is incremental maintenance. New facts arrive -- append them to the log --
and re-running the projector must apply *only* the new ones, not refold the whole history. Append two
more events:

```console runnable
$ cd /home/learner/lab/mv && cat >> events.log <<'LOG'
{"seq": 5, "op": "set", "key": "sprocket", "price": 300}
{"seq": 6, "op": "set", "key": "widget", "price": 475}
LOG
$ python3 project.py
applied 2 event(s), offset now 6, view has 2 key(s)
```

The projector reports `applied 2 event(s)` -- it skipped seq 1 through 4 because the offset said they
were already folded, and applied only 5 and 6. The view now has widget at 475 and a new sprocket at 300:

```console runnable
$ cd /home/learner/lab/mv && cat prices.json; echo
{"sprocket": 300, "widget": 475}
```

This is the heart of a kept-current materialized view: the offset makes application **idempotent** with
respect to re-runs. Run the projector again right now, with no new events, and it applies zero and the
view does not move:

```console runnable
$ cd /home/learner/lab/mv && python3 project.py
applied 0 event(s), offset now 6, view has 2 key(s)
$ cat prices.json; echo
{"sprocket": 300, "widget": 475}
```

That idempotency is what lets a consumer crash and restart safely. Whatever it had applied before the
crash is reflected in the offset it persisted; on restart it resumes from there and never double-applies
a `set` or re-runs a `del` against a key that moved on. Compare that with the dual-write world of the
previous lesson, where a crash at the wrong moment left two systems disagreeing with no way to tell.

```mermaid
stateDiagram-v2
  [*] --> Idle
  Idle --> Reading: new events in log
  Reading --> Applying: seq > offset
  Applying --> Persisted: write view + offset
  Persisted --> Idle: crash-safe resume point
  Reading --> Idle: nothing new (applies 0)
```

## One log, many views

The log does not belong to the projector; the projector is just one reader. Build a completely different
view from the same log without touching the first one -- say, a count of how many change events each key
has seen, which an analytics dashboard might want:

```console runnable
$ cd /home/learner/lab/mv && cat > counts.py <<'PY'
import json
counts = {}
for line in open("events.log"):
    line = line.strip()
    if not line:
        continue
    e = json.loads(line)
    counts[e["key"]] = counts.get(e["key"], 0) + 1
print(json.dumps(counts, sort_keys=True))
PY
$ python3 counts.py
{"gadget": 2, "sprocket": 1, "widget": 3}
```

That view -- `gadget` changed twice, `sprocket` once, `widget` three times -- is a different fold over
the same facts, and building it did not disturb the price view at all. This is the payoff of making the
log the source of truth: views are cheap to add, each is independent, and none of them is privileged.
The database-inside-out idea is exactly this: instead of one monolithic database computing every read
shape internally, you keep the log of changes and materialise whatever read shapes you need as separate,
rebuildable views.

## Throw the view away and rebuild it

The strongest property is that the view is disposable. Delete the price view and its offset entirely --
simulate a corrupted index or a bad deploy -- then run the same projector. With no view and offset 0, it
folds the whole log from the start and reconstructs the identical view:

```console runnable
$ cd /home/learner/lab/mv && rm -f prices.json offset
$ python3 project.py
applied 6 event(s), offset now 6, view has 2 key(s)
$ cat prices.json; echo
{"sprocket": 300, "widget": 475}
```

It reports `applied 6 event(s)` this time -- a full replay -- and the view is byte-for-byte what it was
before you deleted it: widget at 475, sprocket at 300, no gadget. Nothing was lost, because nothing of
value lived in the view; the value lives in the log, and the view is a pure function of it. A full
rebuild and an incremental update are the *same code*; the only difference is whether there was an
offset to start from. That is the elegance of folding a log: `REFRESH` and `apply the next change` stop
being two mechanisms and become one.

```console runnable
$ rm -rf /home/learner/lab/mv
```

A materialized view trades recompute-on-read for store-and-maintain, and the cleanest way to maintain
one is to make it a fold over a change log: apply each event in order, track an offset so you apply each
exactly once, and keep the log as the real source of truth. The view becomes something you can delete
and rebuild without fear, one log can feed as many views as you have read shapes, and the same projector
code both bootstraps a new view and keeps an existing one current. The next lesson takes this one step
further: if the log is the truth and the views are derived, what if you *never* store current state at
all, and keep only the log of events?

```quiz
id: mv-what-is-it
question: "What distinguishes a materialized view from an ordinary (non-materialized) database view?"
options:
  - text: "A materialized view stores the precomputed result so reads are cheap, at the cost of keeping it up to date; an ordinary view recomputes its query on every read, so it is always current but pays the query cost each time"
    correct: true
  - text: "A materialized view is always faster and always current, with no downside"
    correct: false
  - text: "An ordinary view can be indexed; a materialized view cannot"
    correct: false
  - text: "A materialized view holds only the most recent row, while an ordinary view holds all history"
    correct: false
explain: "An ordinary view is a saved query, re-run on every select: current but potentially expensive. A materialized view stores the answer in a read-optimised shape, making reads cheap and moving the cost to maintenance -- you must refresh or incrementally update it when the underlying data changes. The question of how to keep it current is exactly what the fold-over-a-log approach answers, replacing a full REFRESH with applying each change once."
```

```quiz
id: mv-fold
question: "Why can a materialized view be described as a 'fold over a log of changes', and what practical property follows from it?"
options:
  - text: "The view is the result of starting empty and applying each change in order, so it is purely a function of the log; therefore you can delete the view and rebuild it by replaying the log, and get the identical result"
    correct: true
  - text: "The log is a function of the view, so you can regenerate the log by reading the view"
    correct: false
  - text: "Folding means the view compresses the log, so the log can be discarded once the view exists"
    correct: false
  - text: "It only applies to numeric views such as sums, not to key-value views"
    correct: false
explain: "A fold (left reduction) takes an accumulator and a sequence and applies each element in turn: start empty, apply change 1, then change 2, and so on, and the accumulator at the end is the view. Because the view depends only on the log, it is disposable -- deleting it loses nothing, since replaying the log rebuilds it exactly. That is why the log is the source of truth and the view is a cache: all the value is in the log, and the view is a derived, reconstructible shape of it."
```

```quiz
id: mv-offset
question: "The projector records an offset -- the highest sequence number it has folded -- and skips events at or below it on the next run. What does tracking the offset buy you?"
options:
  - text: "Incremental, idempotent maintenance: re-running applies only events newer than the offset, so each change is folded exactly once even across crashes and restarts, and a run with no new events changes nothing"
    correct: true
  - text: "It compresses the log by deleting events below the offset"
    correct: false
  - text: "It lets the view answer queries about past states at that offset"
    correct: false
  - text: "Nothing functional; it is only for monitoring how far behind the view is"
    correct: false
explain: "Without an offset, keeping the view current means refolding the whole log every time, which is a full refresh. The offset lets the projector apply only the events it has not seen, so maintenance is incremental, and it makes re-application idempotent: a run with nothing new applies zero changes, and a consumer that crashes resumes from its persisted offset without double-applying. Note this offset tracks consumption progress; it does not let you query historical state -- that is a separate idea the next lesson explores with event sourcing."
```

```mistakes
- mistake: "Keeping a materialized view current by re-running the full query (REFRESH) on every change"
  fix: "A full recompute re-reads everything to pick up a few new rows, which is slow and leaves the view stale or locked while it runs. Model the view as a fold over a change log and apply only the new events, tracking an offset. Reserve full rebuilds for when you actually want to discard and reconstruct the view."
- mistake: "Treating the materialized view as the source of truth and not keeping the log"
  fix: "The value lives in the log; the view is a derived, disposable function of it. If you discard the log and keep only the view, you lose the ability to rebuild after a corruption or a projection bug, and you cannot add a new view later because there is nothing to fold. Keep the log (compacted if needed) as the authoritative record and treat every view as reconstructible."
- mistake: "Applying events without tracking which ones were already applied"
  fix: "Re-running a projector that does not record an offset refolds the whole log, which is wasteful, and worse, a projector that appends or increments rather than overwrites will double-count on a re-run. Persist the highest sequence number folded and skip anything at or below it, so application is incremental and idempotent across restarts."
- mistake: "Assuming the fold order does not matter"
  fix: "A materialized view is a left fold, so order is the whole point: widget's later price must overwrite its earlier one, and a delete must come after the set it cancels. Apply events strictly in the log's commit order. This is why the log must be totally ordered (per key at least), and why CDC from the WAL -- which preserves commit order -- is the right source."
```

## Practice

```task
id: mv-build-and-rebuild
title: "Fold a log into a view, keep it current, then rebuild it"
goal: |
  Work in `/home/learner/lab/mv`, which the setup has created with an `events.log` holding four events
  (seq 1..4) and a projector `project.py` that folds the log into `stock.json`, tracking its position in
  `offset`. Each event is a JSON line with `seq`, `op` (`set` or `del`), `key`, and for a `set` a
  `qty`. The setup has also truncated `/tmp/evidence.jsonl`.

  1. Run `python3 project.py` to fold the initial four events, then capture `cap view keys_after_initial=<N>`
     where N is the number of keys in `stock.json`.
  2. Append two more events to `events.log`: `{"seq": 5, "op": "set", "key": "bolt", "qty": 12}` and
     `{"seq": 6, "op": "set", "key": "nut", "qty": 99}`. Run the projector again and capture
     `cap view offset_after_append=<the number in the offset file>`.
  3. Record the current `stock.json` as the expected result: capture its `nut` quantity with
     `cap view nut_qty=<N>`.
  4. Delete `stock.json` and `offset`, then run the projector once more to rebuild from scratch. Capture
     `cap rebuild nut_qty=<N>` from the rebuilt `stock.json`. It must equal the value from step 3 --
     the view is a pure function of the log.

  Use the projector as given; do not edit it.
folder: /home/learner/lab/mv
hints:
  - "The projector reads and writes relative paths, so run it from inside `/home/learner/lab/mv`."
  - "Read a quantity out of the JSON view with python: `python3 -c 'import json;print(json.load(open(\"stock.json\"))[\"nut\"])'`."
  - "Append with a heredoc: `cat >> events.log <<'LOG'` ... `LOG`, then `python3 project.py`."
  - "`cap view keys_after_initial=$N` writes one JSON line; `assert-evidence view --where keys_after_initial=2` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  rm -rf /home/learner/lab/mv
  mkdir -p /home/learner/lab/mv
  cat > /home/learner/lab/mv/events.log <<'LOG'
  {"seq": 1, "op": "set", "key": "bolt", "qty": 5}
  {"seq": 2, "op": "set", "key": "washer", "qty": 40}
  {"seq": 3, "op": "set", "key": "bolt", "qty": 8}
  {"seq": 4, "op": "del", "key": "washer"}
  LOG
  cat > /home/learner/lab/mv/project.py <<'PY'
  import json, os
  LOG, VIEW, OFF = "events.log", "stock.json", "offset"
  view = json.load(open(VIEW)) if os.path.exists(VIEW) else {}
  off = int(open(OFF).read()) if os.path.exists(OFF) else 0
  applied, last = 0, off
  for line in open(LOG):
      line = line.strip()
      if not line:
          continue
      e = json.loads(line)
      if e["seq"] <= off:
          continue
      if e["op"] == "set":
          view[e["key"]] = e["qty"]
      elif e["op"] == "del":
          view.pop(e["key"], None)
      last = e["seq"]
      applied += 1
  json.dump(view, open(VIEW, "w"), sort_keys=True)
  open(OFF, "w").write(str(last))
  print(f"applied {applied}, offset {last}, keys {len(view)}")
  PY
checks:
  - name: "after the initial fold the view has one key (bolt; washer was deleted)"
    run: assert-evidence view --where keys_after_initial=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "after appending two events the offset advanced to 6"
    run: assert-evidence view --where offset_after_append=6 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the kept-current view has nut at quantity 99"
    run: assert-evidence view --where nut_qty=99 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "rebuilding from the log reproduces the same nut quantity"
    run: assert-evidence rebuild --where nut_qty=99 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/mv
  python3 project.py
  cap view keys_after_initial=$(python3 -c 'import json;print(len(json.load(open("stock.json"))))')
  cat >> events.log <<'LOG'
  {"seq": 5, "op": "set", "key": "bolt", "qty": 12}
  {"seq": 6, "op": "set", "key": "nut", "qty": 99}
  LOG
  python3 project.py
  cap view offset_after_append=$(cat offset)
  cap view nut_qty=$(python3 -c 'import json;print(json.load(open("stock.json"))["nut"])')
  rm -f stock.json offset
  python3 project.py
  cap rebuild nut_qty=$(python3 -c 'import json;print(json.load(open("stock.json"))["nut"])')
```
