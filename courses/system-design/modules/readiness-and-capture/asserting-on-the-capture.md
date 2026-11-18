---
id: asserting-on-the-capture
title: "Asserting on the capture"
summary: "A check that watches a chaos experiment live is a check that grades at random, because the failure it is looking for is true for only a moment. This lesson closes the evidence contract: you assert an invariant over the captured record with assert-evidence, matching lines by event name and an optional field predicate, and choosing between at-least-one, exactly-N and at-least-N. You also wait out a background writer with a bounded timeout instead of racing it. The discipline here -- a check asserts an invariant over the capture, never a value read from a live race -- is the rule every later lab in the course is graded by."
minutes: 26
objectives:
  - "Assert on captured evidence with assert-evidence by event name and a single field predicate"
  - "Choose between the default at-least-one, --count N and --min N for the invariant you actually mean"
  - "Wait out a background writer with --timeout instead of racing it, and read the tail it prints on failure"
  - "Say why a check asserts an invariant over the capture, never a value read from a live race"
sources:
  - title: "Principles of Chaos Engineering"
    url: https://principlesofchaos.org/
  - title: "Site Reliability Engineering -- Testing for Reliability"
    url: https://sre.google/sre-book/testing-reliability/
resources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems"
    url: https://dataintensive.net/
    kind: book
    note: "Why the failures you want to assert on are transient and timing-dependent in the first place."
---

You now have two halves of a chaos experiment. You can wait for the system to be ready, and you can
capture a transient fact to a durable record the instant it happens. This lesson joins them with the
third piece: turning the record into a verdict. `assert-evidence` reads the evidence file and decides
whether what you captured matches what the experiment was supposed to prove. If it does, the check
passes; if not, it fails and shows you the tail of the evidence so you can see what actually landed.

The reason this is a separate tool and not just a `grep` in the check is that the thing you assert
must be an **invariant**, not a value. An invariant is a statement that is true of every valid run no
matter how the timing fell: *the client that was partitioned saw a failure; the service that was not
partitioned saw a success; three probes were recorded.* A value is something that depends on the exact
run: *the ninety-ninth request took 1,803 milliseconds; the leader was node 2.* If a check asserts a
value, it is tied to one run's accidents and will fail the next time the dice land differently -- and
worse, asserting a value usually means reading it off the live system, which is the race the whole
evidence contract exists to avoid. So the rule, stated once and obeyed everywhere after: a check
asserts an invariant over the capture, never a value read from a live race.

```mermaid
flowchart TB
  subgraph bad["Grading the live race (wrong)"]
    L1[Check runs a request now] --> L2{Did it fail?}
    L2 -->|inside the window| LP[pass]
    L2 -->|window already closed| LF[fail]
    L2 -.->|same run, different<br/>scheduling| LR[random verdict]
  end
  subgraph good["Grading the capture (right)"]
    C1[Experiment captured the<br/>event when it was true] --> C2[assert-evidence reads<br/>the stable record]
    C2 --> C3[invariant holds or not,<br/>same verdict every run]
  end
```

## Matching the evidence

`assert-evidence` takes an event name and an optional single field predicate:

```
assert-evidence <event> [--where k=v] [--count N] [--min N] [--timeout S] [--interval S]
```

It reads the evidence file -- `/tmp/evidence.jsonl` by default, or wherever `EVIDENCE` points -- and
counts the lines whose `event` matches. With `--where k=v` it narrows that to lines that also carry
that exact field and value. Then it judges the count: by default it passes on at least one match,
`--count N` demands exactly N, and `--min N` demands at least N. On success it prints a one-line
summary of what it matched; on failure it prints the tail of the evidence file so you can see why, and
exits non-zero.

Record two probes, one up and one down, and ask the three kinds of question:

```console runnable
$ : > /tmp/evidence.jsonl
$ cap reach ok=1
$ cap reach ok=0
$ assert-evidence reach
assert-evidence ok: event=reach matches=2
```

That is the default: at least one `reach` event exists, so it passes. Now narrow it with a field
predicate -- assert that the capture contains a failure, which is the invariant a partition experiment
would want to prove:

```console runnable
$ assert-evidence reach --where ok=0
assert-evidence ok: event=reach where=ok=0 matches=1
```

The predicate matched the one line with `"ok":0`, so it passed. Note that `--where` matches a value
whether the capture wrote it as a number or a string, so `ok=0` finds `"ok":0` and would also find
`"ok":"0"` -- you state the value you mean and the tool handles the quoting.

## Exactly, or at least

The count modifier is where you say precisely how strong the invariant is, and choosing it carelessly
is the most common way to write a check that is either too loose to catch the bug or too tight to
survive an honest run.

Use the default -- at least one -- when the invariant is simply *this happened at all*: a failure was
observed, an election started, a write was rejected. Use `--count N` when the exact number is part of
the invariant and is fixed by the experiment: you sent exactly three requests during the partition, so
exactly three failures were captured, and a fourth would mean something leaked. Use `--min N` when you
need a floor but the ceiling is not fixed: at least three heartbeats arrived, maybe more depending on
timing, and more is fine.

```console runnable
$ assert-evidence reach --count 2
assert-evidence ok: event=reach matches=2
$ assert-evidence reach --where ok=1 --count 1
assert-evidence ok: event=reach where=ok=1 matches=1
$ assert-evidence reach --where ok=1 --min 1
assert-evidence ok: event=reach where=ok=1 matches=1
```

Two `reach` events total, exactly one of them `ok=1`, and at least one `ok=1` -- all true, all pass.
The trap is reaching for `--count` when the number is not actually fixed. If timing can produce three
or four heartbeats depending on the run, `--count 3` will fail half the time and `--min 3` is what you
meant. Match the modifier to what the experiment guarantees, not to what one run happened to produce.

See a failure, so you know what one looks like. Assert something the capture does not contain:

```console runnable
$ assert-evidence reach --where ok=2
assert-evidence FAILED: event=reach where=ok=2 matches=0 want=
--- tail of /tmp/evidence.jsonl ---
```

It failed, said what it was looking for and how many it found (zero), and printed the tail of the
evidence file. That tail is the first thing you read when a lab fails: it shows you what the experiment
actually captured, which is usually enough to tell a real failure from a mistake in the check.

## Waiting for a writer instead of racing it

Sometimes the evidence is still being written when the check runs -- a background process is driving
the experiment and capturing as it goes. Asserting once, immediately, would race that writer and might
look before the event has landed. `--timeout` turns the single check into a bounded poll, the same
shape as `wait-for`: it re-reads the evidence and re-tests the count until the assertion holds or the
timeout expires.

Here a background job captures a `settled` event three seconds from now, and the assertion waits for
it rather than failing on the empty file:

```console runnable
$ : > /tmp/evidence.jsonl
$ (sleep 3; cap settled phase=done) &
[1] 10878
$ assert-evidence settled --where phase=done --timeout 10
assert-evidence ok: event=settled where=phase=done matches=1
[1]+  Done                       ( sleep 3; cap settled phase=done )
```

Without the timeout that assertion would have run against an empty file and failed instantly. With it,
the check polls for up to ten seconds, sees the line appear at around three, and passes. This is how a
check waits out an experiment that is still running: a bounded poll on the evidence, never a fixed
sleep and never a live observation.

```mermaid
stateDiagram-v2
  [*] --> Checking
  Checking --> Checking: count not yet met,<br/>sleep interval, re-read file
  Checking --> Passed: invariant holds
  Checking --> Failed: timeout expired
  Passed --> [*]: exit 0, print match summary
  Failed --> [*]: exit 1, print tail of evidence
```

## The whole contract in one picture

The three tools are one method. Wait for readiness so the experiment starts against a system that is
actually up. Capture each transient fact with `cap` the instant it is true, so a moment that cannot be
re-observed becomes a line that can be re-read. Assert the invariant with `assert-evidence` over that
capture, so the verdict is the same every run regardless of how the timing fell. Any lab that skips
the middle step and asserts on the live system is grading a race, and a race grades at random. That is
why the partial-failure experiment in the next part captures each client's result and asserts the
invariant -- one client saw the service as dead, another saw it as alive -- against the records, never
against the live network. You are learning the grading contract before the experiments that depend on
it.

```quiz
id: aoc-invariant-not-value
question: "Which is a sound thing for a chaos check to assert, and which is not?"
options:
  - text: "Sound: at least one request was captured with ok=0 during the partition. Unsound: the failed request's latency was exactly 1803 ms"
    correct: true
  - text: "Sound: the leader was node 2. Unsound: an election was captured at all"
    correct: false
  - text: "Both are equally sound; assert-evidence treats values and invariants the same"
    correct: false
  - text: "Sound: the ninety-ninth request took over 1500 ms. Unsound: a failure was observed"
    correct: false
explain: "An invariant is true of every valid run no matter how the timing fell -- a failure was observed, an election happened, a write was rejected. A value -- an exact latency, which node won -- is an accident of one run, so a check that asserts it fails the next time the dice land differently, and usually means reading the live system, which is the race the capture exists to avoid. Assert the invariant over the capture; never the value, never the race."
```

```quiz
id: aoc-count-vs-min
question: "An experiment sends exactly three requests while a partition is up, and separately a follower sends heartbeats whose count varies with timing. How should the checks assert each?"
options:
  - text: "`--count 3` for the three requests, because the number is fixed by the experiment; `--min N` for the heartbeats, because the floor matters but the exact count does not"
    correct: true
  - text: "`--min 3` for both, because --min is always safer than --count"
    correct: false
  - text: "`--count` for both, because an experiment should always produce a fixed number of events"
    correct: false
  - text: "The default (at least one) for both, because the exact count never matters to an invariant"
    correct: false
explain: "Match the modifier to what the experiment guarantees. The three requests are fixed by the experiment, so exactly three failures should be captured and a fourth would mean a leak -- that is --count 3. The heartbeat count depends on timing, so a floor is the real invariant and a fixed count would fail on honest runs -- that is --min. Reaching for --count when the number is not actually fixed is the classic way to write a flaky check."
```

```quiz
id: aoc-timeout
question: "A background process drives an experiment and captures events as it goes. Your check runs `assert-evidence done` once, immediately, and it fails even though the run is correct. What is the fix?"
options:
  - text: "Add --timeout S so the assertion polls the evidence until the event lands or the budget expires, instead of testing the file once before the writer got there"
    correct: true
  - text: "Add a `sleep 10` before the assertion so the writer has finished"
    correct: false
  - text: "Have the check observe the live system instead of the evidence file"
    correct: false
  - text: "Switch to --count 0, since the event has not been written yet"
    correct: false
explain: "The check raced the writer and looked at an empty-enough file before the event landed. --timeout turns the one-shot assertion into a bounded poll, re-reading the evidence until the invariant holds or the budget runs out -- the same discipline as wait-for. A fixed sleep would be a bet on how fast the writer is, which is the habit the first lesson of this module retired; observing the live system would be the race the evidence contract exists to avoid."
```

## Practice

```task
id: assert-the-flap
title: "Assert the invariant on the captured flap"
goal: |
  Work in `/home/learner/lab/readiness/assert`. The setup has truncated `/tmp/evidence.jsonl`.

  You are probing a service that blips: it is up, then momentarily down, then up again. Record three
  probes as the event `probe` with a field `up`, written as 1 for reachable and 0 for unreachable, in
  this order: up=1, up=0, up=1.

  Then, asserting on the capture rather than on the live service, confirm the invariant that the
  service flapped and recovered, and write one file:

  1. `verdict.txt`: the single word `FLAPPED`, written only if `assert-evidence` confirms the capture
     contains both a down probe (up=0) and an up probe (up=1).

  You never look at the live service for the verdict -- the whole point is that the record is stable
  and the moment was not.
folder: /home/learner/lab/readiness/assert
setup: |
  mkdir -p /home/learner/lab/readiness/assert
  rm -f /home/learner/lab/readiness/assert/*.txt
  : > /tmp/evidence.jsonl
hints:
  - "Capture first: three `cap probe up=...` lines in the given order, with up as 1 or 0 so it lands as a number."
  - "`assert-evidence probe --where up=0 --min 1` confirms a failure was captured; the up=1 side is the same with --min 2."
  - "Chain the two assertions and only write the file if both pass: `assert-evidence ... >/dev/null && assert-evidence ... >/dev/null && echo FLAPPED > verdict.txt`."
checks:
  - name: "Exactly three probes were captured"
    run: assert-evidence probe --count 3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The capture proves a failure happened"
    run: assert-evidence probe --where up=0 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The capture proves recovery, with two reachable probes"
    run: assert-evidence probe --where up=1 --min 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The verdict, asserted on the capture, reads FLAPPED"
    run: cd /home/learner/lab/readiness/assert && test -s verdict.txt && cat verdict.txt
    expect: FLAPPED
solution: |
  cd /home/learner/lab/readiness/assert
  cap probe up=1
  cap probe up=0
  cap probe up=1
  assert-evidence probe --where up=0 --min 1 >/dev/null \
    && assert-evidence probe --where up=1 --min 2 >/dev/null \
    && echo FLAPPED > verdict.txt
```

That is the module. You wait for readiness instead of sleeping, you capture each transient fact the
instant it is true, and you assert the invariant over the capture instead of racing the live system.
Every chaos lab from here on -- partitions, clock skew, failovers, split brain -- is built from these
three moves, and when one of those labs grades cleanly while the system underneath it is misbehaving
on purpose, this contract is the reason.
