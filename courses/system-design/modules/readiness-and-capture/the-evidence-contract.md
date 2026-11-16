---
id: the-evidence-contract
title: "The evidence contract"
summary: "A chaos experiment produces facts that are true for only a moment -- this request failed, that node saw the leader go away at this millisecond -- and a moment later the system has moved on and the fact is gone. This lesson is about catching those moments before they vanish. The cap helper appends one JSON object per line to /tmp/evidence.jsonl, a format chosen so a transient event becomes a durable record you can read back, grep, count and assert on later. You record a handful of events, see exactly how cap decides to quote a value or leave it bare, point the file somewhere else to keep runs apart, and read the evidence back."
minutes: 22
objectives:
  - "Record an event with cap as one JSON line in /tmp/evidence.jsonl, carrying t, event and your own fields"
  - "Predict when cap writes a value unquoted (a number) and when it quotes it (everything else)"
  - "Point EVIDENCE at another file to keep separate runs from bleeding into each other"
  - "Read the evidence back with grep and tail, and say why one object per line is the point"
sources:
  - title: "Principles of Chaos Engineering"
    url: https://principlesofchaos.org/
  - title: "Site Reliability Engineering -- Monitoring Distributed Systems"
    url: https://sre.google/sre-book/monitoring-distributed-systems/
resources:
  - title: "JSON Lines (newline-delimited JSON)"
    url: https://jsonlines.org/
    kind: reference
    note: "The one-object-per-line convention cap writes, and why it streams and appends cleanly."
---

The previous lesson solved the first problem of a chaos experiment: knowing when the system is ready
to be broken. This lesson solves the second: knowing what happened once you break it. That turns out
to be harder than it looks, and the reason is timing.

The interesting events in a distributed system are transient. A request fails *right now*, while the
partition is up; a second later you heal the partition and the same request succeeds. A follower
notices the leader is gone at a particular instant and starts an election; moments later there is a
new leader and the gap has closed. If you try to observe these facts by asking the live system -- run
the request, see if it fails -- you are racing the event. Whether your observation lands inside the
failure window or after it depends on scheduling you do not control, so the same test passes and fails
at random. A fact that is only true for a moment cannot be checked by looking at the system later,
because by then it is not true any more.

The fix is to write the fact down the instant it happens, and check the writing, not the system. You
**capture** the transient event to a durable record while it is happening, and everything downstream
-- counting, asserting, debugging -- reads the record. The record does not move even though the moment
it recorded is long gone. This split, capture now and assert later, is the backbone of every lab in
this course, and `cap` is the tool that does the capturing.

## One line, one event

`cap` takes an event name and any number of `key=value` pairs, and appends exactly one line of JSON to
an evidence file:

```
cap <event> [k=v ...]
```

Start with a clean file and record two requests -- one that succeeded fast, one that failed slow:

```console runnable
$ : > /tmp/evidence.jsonl
$ cap request path=/ status=200 ms=12
$ cap request path=/login status=503 ms=1800
$ cat /tmp/evidence.jsonl
{"t":1794648591959,"event":"request","path":"/","status":200,"ms":12}
{"t":1794648592169,"event":"request","path":"/login","status":503,"ms":1800}
```

Two lines, each a complete JSON object. Every object `cap` writes carries two fields you did not
type. `t` is the wall-clock time the event was captured, in Unix milliseconds, so the record knows
*when* as well as *what* -- and when you capture many events, `t` is how you put them back in order.
`event` is the name you gave, and it is the handle everything downstream matches on. After those come
your own fields, in the order you wrote them.

The format is deliberate. One JSON object per line -- the convention called JSON Lines -- is the
format that survives being appended to concurrently and read back a line at a time. A single giant
JSON array would mean rewriting the closing bracket on every append and would be unreadable until the
experiment finished. One object per line means a background writer can keep adding events while a
reader tails the file, which is exactly the shape of a chaos experiment: something is breaking things
and recording as it goes, and you want to watch the evidence accumulate.

```mermaid
sequenceDiagram
  participant Exp as Experiment
  participant Cap as cap
  participant File as /tmp/evidence.jsonl
  participant Chk as check (later)
  Exp->>Cap: cap request status=503 ms=1800
  Cap->>File: append one JSON line
  Note over File: the transient moment<br/>is now durable
  Exp->>Exp: heal, system moves on
  Chk->>File: read the line back
  Note over Chk: asserts on the record,<br/>not the live system
```

## When a value is quoted and when it is bare

Look again at those two lines and notice that `status` and `ms` are bare numbers -- `"status":200` --
while `path` is quoted -- `"path":"/"`. That is not random. `cap` looks at each value and, if it looks
like a number (an optional minus sign, digits, and an optional decimal part), writes it unquoted;
everything else it quotes as a JSON string. That is the rule in full, and it matters because the thing
that reads the evidence back cares about the difference. A field you will compare as a number -- a
status code, a latency, a count, a boolean written as 0 or 1 -- should be a number in the JSON so the
record is honest about its type.

Watch the boundary. A plain integer is a number; a version string with dots in the wrong places, or
anything with a letter, is a string:

```console runnable
$ : > /tmp/evidence.jsonl
$ cap edge n=42 neg=-7 frac=1.5 ver=1.2.3 code=abc empty=
$ cat /tmp/evidence.jsonl
{"t":1794648592828,"event":"edge","n":42,"neg":-7,"frac":1.5,"ver":"1.2.3","code":"abc","empty":""}
```

`n`, `neg` and `frac` came out bare because they match the number shape. `ver` has two dots so it is
not a number and gets quoted. `code` has letters and gets quoted. `empty` had nothing after the `=`,
which is not a number, so it becomes the empty string `""`. Knowing this, you will write `ok=1` and
`ok=0` for a boolean rather than `ok=true`, because `1` and `0` come back as numbers you can compare,
and that is the convention the whole course uses.

## Keeping runs apart

`cap` writes to `/tmp/evidence.jsonl` by default, and so does `assert-evidence` read from it. That
shared default is convenient -- most of the time you want one experiment writing and one check reading
the same file -- but sometimes you want a run that does not touch the shared file, so the `EVIDENCE`
environment variable overrides the path for both tools:

```console runnable
$ EVIDENCE=/tmp/run2.jsonl cap boot node=n1 role=leader
$ cat /tmp/run2.jsonl
{"t":1794648593224,"event":"boot","node":"n1","role":"leader"}
$ cat /tmp/evidence.jsonl
{"t":1794648592828,"event":"edge","n":42,"neg":-7,"frac":1.5,"ver":"1.2.3","code":"abc","empty":""}
```

The `boot` event went to `run2.jsonl` and the shared file still holds only the edge-case line from
before. Resetting a run is therefore just truncating the file you are about to write, which is why
every task's setup begins with `: > /tmp/evidence.jsonl` -- it starts the experiment with a clean
record so a count means what you think it means.

## Reading the evidence back

Because every line is a self-contained JSON object with the event name right there in the text, you do
not need a JSON parser to read evidence back -- a fixed-string grep on the event handle is enough to
pull the lines for one event, and `wc -l` counts them:

```console runnable
$ : > /tmp/evidence.jsonl
$ cap probe up=1
$ cap probe up=0
$ cap probe up=1
$ grep -F '"event":"probe"' /tmp/evidence.jsonl | wc -l
3
```

Three `probe` lines, counted without parsing anything. And because the file grows a line at a time,
you can watch a running experiment by tailing it. Here a background writer adds a tick a second while
you read what has landed so far:

```console runnable
$ : > /tmp/evidence.jsonl
$ (for i in 1 2 3; do cap tick n=$i; sleep 1; done) &
[1] 11266
$ sleep 2; tail -n 2 /tmp/evidence.jsonl
{"t":1794648596031,"event":"tick","n":2}
{"t":1794648597037,"event":"tick","n":3}
```

That is the capture half of the contract. You will almost never read evidence back by hand like this
in a real lab -- the next lesson introduces `assert-evidence`, which does the grep-and-count for you
and turns it into a pass-or-fail invariant -- but it is worth seeing that there is no magic under it.
The evidence is a plain text file of plain JSON lines. You could open it in an editor, mail it to a
colleague, or diff two runs. Durable, inspectable, and boring, which is exactly what you want a record
of a chaos experiment to be.

```quiz
id: ec-why-capture
question: "Why does a chaos lab capture a transient event to a file with `cap` rather than having a check observe the live system?"
options:
  - text: "The event is true only for a moment, so observing it live races the system and grades at random; a captured record is stable and can be checked any time after"
    correct: true
  - text: "Writing to a file is faster than making a network request, so the test runs quicker"
    correct: false
  - text: "Checks are forbidden from touching the system under test, so they must read files"
    correct: false
  - text: "cap compresses the evidence so it takes less disk than observing live"
    correct: false
explain: "The hard property of the interesting events -- a request failing during a partition, a leader disappearing -- is that they are true only inside a narrow window. Observe them live and whether you land inside the window is a race you do not control, so the same check passes and fails nondeterministically. Capturing writes the fact down the instant it is true, and the record stays true forever, so the assertion that reads it is deterministic."
```

```quiz
id: ec-quoting
question: "You run `cap result ok=1 region=us-east latency=23`. Which values does cap write unquoted in the JSON?"
options:
  - text: "ok and latency, because they match the number shape; region is quoted because it has letters and a dash"
    correct: true
  - text: "All three, because every value after the event name is a number field"
    correct: false
  - text: "None; cap quotes every value as a JSON string for safety"
    correct: false
  - text: "Only ok, because cap only ever leaves a single-digit value bare"
    correct: false
explain: "cap tests each value against a number shape -- optional minus, digits, optional decimal -- and writes a match unquoted and everything else quoted. 1 and 23 are numbers; us-east is not, so it becomes a JSON string. This is why the course writes booleans as ok=1 and ok=0: they come back as numbers you can compare with a field predicate, whereas ok=true would be the string \"true\"."
```

```quiz
id: ec-jsonlines
question: "Why does cap write one JSON object per line instead of building a single JSON array of all events?"
options:
  - text: "One object per line can be appended to concurrently and read back a line at a time, so a background writer can record while a reader tails the growing file"
    correct: true
  - text: "A JSON array would exceed the maximum file size the sandbox allows"
    correct: false
  - text: "grep cannot search inside a JSON array, but it can search a plain file"
    correct: false
  - text: "One object per line is the only format assert-evidence understands; arrays would also work for cap alone"
    correct: false
explain: "A single array would need its closing bracket rewritten on every append and would not be valid JSON until the experiment finished, so nothing could read it mid-run. Newline-delimited JSON appends cleanly and is readable the instant each line lands, which matches how an experiment actually runs: something breaks things and records as it goes while a check watches the evidence accumulate."
```

## Practice

```task
id: record-three-deploys
title: "Record events and read them back"
goal: |
  Work in `/home/learner/lab/readiness/evidence`. The setup has truncated `/tmp/evidence.jsonl` so you
  start with a clean record.

  Imagine rolling a deploy out to three regions: eu and us succeed, ap fails. Record each as the event
  `deploy` with a `region` field and an `ok` field written as 1 for success and 0 for failure:

  - `deploy region=eu ok=1`
  - `deploy region=us ok=1`
  - `deploy region=ap ok=0`

  Then, reading the evidence back, write one file:

  1. `failed.txt`: the region that failed, extracted from the evidence file (just `ap`, nothing else).

  Write `ok` as 1 and 0 so the values land in the JSON as numbers, not strings.
folder: /home/learner/lab/readiness/evidence
setup: |
  mkdir -p /home/learner/lab/readiness/evidence
  rm -f /home/learner/lab/readiness/evidence/*.txt
  : > /tmp/evidence.jsonl
hints:
  - "`cap deploy region=eu ok=1` appends one JSON line; the t and event fields are added for you."
  - "The failed line is the one with `\"ok\":0` in it; grep for that, then pull the region value out."
  - "`grep -F '\"ok\":0' /tmp/evidence.jsonl | sed 's/.*\"region\":\"//; s/\".*//'` leaves just the region."
checks:
  - name: "Three deploy events were recorded"
    run: grep -c '"event":"deploy"' /tmp/evidence.jsonl
    expect: "3"
  - name: "The eu line quotes the region and leaves ok as a bare number"
    run: grep -F '"region":"eu"' /tmp/evidence.jsonl | grep -q '"ok":1' && echo OK
    expect: OK
  - name: "The failed region was captured with ok=0"
    run: grep -F '"region":"ap"' /tmp/evidence.jsonl | grep -q '"ok":0' && echo OK
    expect: OK
  - name: "The read-back names the failed region"
    run: cd /home/learner/lab/readiness/evidence && test -s failed.txt && cat failed.txt
    expect: "ap"
solution: |
  cd /home/learner/lab/readiness/evidence
  cap deploy region=eu ok=1
  cap deploy region=us ok=1
  cap deploy region=ap ok=0
  grep -F '"ok":0' /tmp/evidence.jsonl | sed 's/.*"region":"//; s/".*//' > failed.txt
```

The evidence file is now a durable, grep-able record of a thing that happened. The last lesson of this
module turns that record into a verdict: instead of counting lines by hand, you state the invariant
the experiment was meant to prove and let `assert-evidence` check it against the capture.
