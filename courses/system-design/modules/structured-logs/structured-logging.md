---
id: structured-logging
title: "Structured logging"
summary: "A log line written for a human to read is a dead end for a machine: grep can find the word error, but it cannot answer how many requests to /checkout returned a 500 in the last hour, because that fact is smeared across free text in a shape no two log lines share. A structured log is an event, not a sentence -- one object per line with named fields -- and once every log is an object you can filter, count and group by field instead of by regular expression. This lesson emits logs as structured events, queries them by field with jq, and shows exactly where grep on free text gives a confident wrong answer."
minutes: 28
objectives:
  - "Contrast a free-text log line with a structured event, and say what each makes easy or impossible"
  - "Name the fields every structured event should carry, and why a stable schema matters more than the wording"
  - "Emit logs as one JSON object per line and query them by field rather than by regular expression"
  - "Show a concrete query that grep on free text gets wrong, and the same query answered exactly on structured events"
  - "Weigh the costs of structured logging: volume, field cardinality, and leaking sensitive values into a field"
sources:
  - title: "Site Reliability Engineering -- Monitoring Distributed Systems"
    url: https://sre.google/sre-book/monitoring-distributed-systems/
  - title: "The Site Reliability Workbook -- Monitoring"
    url: https://sre.google/workbook/monitoring/
resources:
  - title: "OpenTelemetry -- Logs data model"
    url: https://opentelemetry.io/docs/specs/otel/logs/data-model/
    kind: reference
    note: "The fields a log record carries once it is an event: timestamp, severity, body, and a bag of attributes."
  - title: "jq manual"
    url: https://jqlang.github.io/jq/manual/
    kind: reference
    note: "The filter language used here to query newline-delimited JSON logs by field."
---

A log line is the oldest observability tool there is, and the way most of them are written has not
changed since the first program printed a sentence to a terminal: a timestamp, a level, and a chunk
of English with values interpolated into it.

```
2026-11-13 10:00:04 ERROR checkout failed for user 4821: payment declined after 1832ms
```

A person reading that one line understands it instantly. That is exactly the problem, because a
person reading one line is not the job. The job is a machine reading ten million lines and answering
*how many checkouts failed with a declined payment in the last hour, broken down by how long they
took.* That sentence has the user id, the reason and the latency in it, but they are not **fields**,
they are words in a template, and the template is one of a hundred a hundred different engineers
wrote. The user id is after `user`, except where someone wrote `uid=`, except where the id is an
email. The latency is `1832ms`, except where it is `1.8s`, except where that line does not log
latency at all. You cannot `GROUP BY` an English sentence.

A **structured log** throws the sentence away and keeps the facts. Each log is an **event**: one
object, with named fields, serialized so a machine can parse it back without guessing. The usual
serialization is one JSON object per line, which the tools call newline-delimited JSON or NDJSON:

```
{"ts":"2026-11-13T10:00:04Z","level":"error","service":"checkout","event":"payment_declined","user_id":4821,"latency_ms":1832}
```

The human readability dropped a little. Everything else went up. Now *how many payment declines over
1500ms in the last hour* is a filter on three fields, not a regular expression anyone has to get
right, and it returns the same answer whoever asks it and however the message was once worded.

## The line is for a person, the event is for a query

The deepest way to see the difference is to ask what the unit of a log *is*. In the free-text world
the unit is a line of prose aimed at a human reading a terminal. In the structured world the unit is
an event aimed at a query engine, and the human reading is a secondary use that a viewer renders back
into something readable when needed. You are not writing sentences anymore; you are emitting rows.

```mermaid
flowchart LR
  subgraph FT["Free-text line"]
    A["one English sentence<br/>values interpolated in"] --> B["read by a human, one at a time"]
    A --> C["queried by grep + regex<br/>fragile, template-specific"]
  end
  subgraph ST["Structured event"]
    D["one JSON object<br/>named fields"] --> E["rendered for a human on demand"]
    D --> F["filter / count / group by field<br/>exact, schema-stable"]
  end
```

Once a log is an object, a few fields earn their place on every event, no matter what the event is:

- **`ts`** -- an ISO-8601 timestamp in UTC, so lines from different machines sort and join. Local
  time with no offset is how two true orderings become one false one.
- **`level`** -- the severity, from a small fixed set (`debug`, `info`, `warn`, `error`). It is a
  field you filter on, not a prefix you grep for.
- **`service`** and usually an instance or host id -- *who emitted this*, so one query can span a
  fleet and still tell the nodes apart.
- **`event`** -- a short, stable name for *what kind of thing happened* (`http_request`,
  `payment_declined`, `cache_miss`). This is the field you group by, so it must be a closed
  vocabulary, not a free string. `event:"payment_declined"` is queryable; a message of
  `"the payment for order 55 was declined"` is not.
- Then the **context**: whatever fields this particular event is about -- `user_id`, `status`,
  `latency_ms`, `path`. These are the columns your later queries slice by.

The wording of a human-facing message can still ride along in a `msg` field for the person reading,
but it carries no query weight. The schema is the contract. Rename `latency_ms` to `duration_ms`
halfway through a quarter and you have quietly split every latency query in two, the same way an
unannounced column rename breaks every report built on a table.

## Emit events, then query them by field

Here is a service that does the right thing: one JSON object per request, every object the same
shape. We drive a fixed little workload through it so the counts below are something you can check
rather than something that drifts.

```console runnable
$ docker run --rm --name api alpine:3.21 sh -c '
> for r in "GET /cart 200 40" "POST /checkout 500 1832" "GET /cart 200 55" "GET /item 404 12" "POST /checkout 200 220"; do
>   set -- $r
>   lvl=info; [ "$3" -ge 500 ] && lvl=error
>   printf "{\"ts\":\"2026-11-13T10:00:00Z\",\"level\":\"%s\",\"service\":\"api\",\"event\":\"http_request\",\"method\":\"%s\",\"path\":\"%s\",\"status\":%s,\"latency_ms\":%s}\n" "$lvl" "$1" "$2" "$3" "$4"
> done' | tee /tmp/api.ndjson
{"ts":"2026-11-13T10:00:00Z","level":"info","service":"api","event":"http_request","method":"GET","path":"/cart","status":200,"latency_ms":40}
{"ts":"2026-11-13T10:00:00Z","level":"error","service":"api","event":"http_request","method":"POST","path":"/checkout","status":500,"latency_ms":1832}
{"ts":"2026-11-13T10:00:00Z","level":"info","service":"api","event":"http_request","method":"GET","path":"/cart","status":200,"latency_ms":55}
{"ts":"2026-11-13T10:00:00Z","level":"info","service":"api","event":"http_request","method":"GET","path":"/item","status":404,"latency_ms":12}
{"ts":"2026-11-13T10:00:00Z","level":"info","service":"api","event":"http_request","method":"POST","path":"/checkout","status":200,"latency_ms":220}
```

Every line is the same object with the same keys. That sameness is the whole point: a query written
against one line works against all of them. Now answer a real question -- *which requests errored, and
on what path* -- as a filter on fields, with `jq` reading the NDJSON one object at a time:

```console runnable
$ jq -c 'select(.status >= 500) | {path, status, latency_ms}' /tmp/api.ndjson
{"path":"/checkout","status":500,"latency_ms":1832}
```

Count them without reading them, and group by path, which is the query the free-text log could not
answer at all:

```console runnable
$ jq -s 'map(select(.status >= 500)) | length' /tmp/api.ndjson
1
$ jq -s 'group_by(.path) | map({path: .[0].path, n: length}) ' /tmp/api.ndjson
[
  {
    "path": "/cart",
    "n": 2
  },
  {
    "path": "/checkout",
    "n": 2
  },
  {
    "path": "/item",
    "n": 1
  }
]
```

The `status >= 500` is a numeric comparison on a field that is a number, not a string match on the
characters `5 0 0`. That distinction is the next section, because it is where grep quietly lies.

## The query grep gets wrong

Take the same five requests, but logged as free text the way most services still do it, and throw in
one honest-looking line that is not an error at all:

```console runnable
$ cat > /tmp/api.log <<'EOF'
2026-11-13T10:00:00Z GET /cart 200 40ms
2026-11-13T10:00:00Z POST /checkout 500 1832ms
2026-11-13T10:00:00Z GET /cart 200 55ms
2026-11-13T10:00:00Z GET /item 404 12ms
2026-11-13T10:00:00Z POST /checkout 200 500ms
EOF
```

Now count the server errors the way a tired engineer does it at two in the morning: grep for 500.

```console runnable
$ grep -c 500 /tmp/api.log
2
```

Two. There is one server error in that file. The last line is a *successful* checkout that happened
to take 500ms, and `500ms` contains `500`, so grep counted it as a failure. The regex has no idea
which `500` is a status and which is a latency, because in free text they are the same three
characters sitting in different places that only a human knows how to tell apart. You can make the
regex smarter -- anchor the status to its column -- and you will have encoded the exact format of
*this* log into your query, which the next engineer's slightly different format will break. On the
structured events there is nothing to get wrong, because the status is a field and the latency is a
different field:

```console runnable
$ jq -s 'map(select(.status >= 500)) | length' /tmp/api.ndjson
1
```

One. The number is right because the question was asked of a field whose meaning is fixed, not of a
substring whose meaning depends on where it landed. This is the entire argument for structured logging
in a single off-by-one: not that it is tidier, but that queries over it are *correct*, and queries
over free text are correct only by accident and only until the format drifts.

## What it costs

Structured logging is not free, and pretending it is leads to the three ways teams hurt themselves
with it.

The first cost is **volume**. A JSON object is bigger than the line it replaced, and structured logs
tempt you to add more fields because adding one is cheap. Ten fields per event times a few billion
events a day is a storage and ingestion bill that is real, and the usual answer is **sampling**: keep
every error and warning, keep a fraction of the routine successes, because the thousandth identical
`status:200` teaches you nothing the first hundred did not. Sampling is a policy you decide on
purpose, not something that happens to you when the disk fills.

The second cost is **field cardinality**, and it is the one that bites later. A field whose value is
drawn from a small set -- `status`, `method`, `event` -- is cheap to index and group by. A field whose
value is nearly unique per event -- a full URL with query string, a user id, a request id -- has high
cardinality, and if your logging backend tries to index it, the index can cost more than the logs. The
rule that keeps you out of trouble is the same one the metrics lessons hammer: high-cardinality values
belong in the log event, where you look them up after you have narrowed down with a low-cardinality
field, and they do **not** belong as metric labels, where each distinct value is a new time series. A
structured log is the right home for the user id precisely because a metric is the wrong one.

The third cost is the quiet one: **a field is a decision to store a value forever**, and some values
should never be stored. The moment logging is a bag of fields, it is trivially easy to drop a password,
a card number, a full auth token or a user's email into an event, where it is now replicated across
every node of your log pipeline and every backup of it. Free text at least made you write the value
out; a structured field invites you to attach the whole request object and move on. Decide what must
never enter a log field, and enforce it at the logging boundary, because a secret in a log is a breach
with a timestamp on it.

```mermaid
flowchart TB
  E["a structured event"] --> V{what kind of field?}
  V -->|"low cardinality<br/>status, method, event"| G["cheap to group and index<br/>good metric label too"]
  V -->|"high cardinality<br/>user_id, url, request_id"| L["keep in the log, look up after narrowing<br/>never a metric label"]
  V -->|"sensitive<br/>password, token, card, email"| R["redact at the boundary<br/>never store"]
```

## Putting it away

```console runnable
$ rm -f /tmp/api.ndjson /tmp/api.log
```

A structured log is a row, not a sentence. You give up a little of the instant readability of a line
of prose and you get back the ability to ask exact questions -- how many, of what kind, on which path,
over what latency -- and get the same answer every time, because the facts live in named fields instead
of smeared through English. Keep a stable schema, always carry the timestamp, level, service and event
name, put high-cardinality context in fields and never in metric labels, sample the routine, and keep
secrets out. The next lesson threads one more field through every event -- a correlation id -- so that
all the events belonging to a single request can be pulled back together across the services that
handled it.

```quiz
id: sl-why-structured
question: "Why can a free-text log line not answer 'how many requests to /checkout returned a 500, grouped by latency bucket', while a structured event can?"
options:
  - text: "In free text the status, path and latency are words in a template that varies line to line, so there is nothing stable to filter and group by; in a structured event they are named fields with fixed meaning, so the query is an exact filter and group-by rather than a regex guess"
    correct: true
  - text: "Free-text logs are stored compressed, so grep cannot read them, whereas JSON is stored uncompressed"
    correct: false
  - text: "Structured logs are sorted by status on write, so the grouping is already done"
    correct: false
  - text: "grep cannot count, so any counting question needs JSON"
    correct: false
explain: "The unit of a free-text log is a sentence aimed at a human, with values interpolated into a template that different code paths word differently. You cannot GROUP BY a sentence. A structured event makes status, path and latency named fields with a stable schema, so the query filters and groups on fields whose meaning does not change with the wording, and returns the same answer whoever asks it."
```

```quiz
id: sl-grep-500
question: "A free-text log has a line `POST /checkout 200 500ms` for a successful but slow request. You run `grep -c 500` to count server errors. What happens, and why does the structured query not have the problem?"
options:
  - text: "grep counts that line as an error because the latency 500ms contains the characters 500; the structured query filters on `.status >= 500`, a numeric comparison on a field whose meaning is fixed, so the slow success is not counted"
    correct: true
  - text: "grep correctly ignores the line because 500ms is not a word boundary match for 500"
    correct: false
  - text: "Both queries miscount, because 500 is ambiguous in any representation"
    correct: false
  - text: "The structured query also counts it, because 500 appears in the latency field too"
    correct: false
explain: "In free text, a status 500 and a latency of 500ms are the same three characters in different places, and a substring match cannot tell them apart, so grep overcounts. In the structured event the status is a separate numeric field, and `.status >= 500` compares the number, so a successful request that merely took 500ms is never mistaken for a server error. Queries over free text are correct only by accident and only until the format drifts."
```

```quiz
id: sl-cardinality
question: "You have a `user_id` that is nearly unique per request. Where should it live, and where must it not?"
options:
  - text: "It belongs as a field on the structured log event, where you look it up after narrowing with low-cardinality fields; it must not be a metric label, because each distinct value becomes a new time series"
    correct: true
  - text: "It belongs as a metric label so you can alert per user, and also as a log field"
    correct: false
  - text: "It should be hashed and used as both a label and a field, which removes the cardinality cost"
    correct: false
  - text: "It should not be logged at all, because any per-user value is sensitive"
    correct: false
explain: "High-cardinality context is exactly what a structured log is for: you filter down with low-cardinality fields like status and event, then read the user_id off the few events that match. The same value as a metric label is a disaster, because a metric with a user_id label spawns one time series per user and the backend's cost grows with your user count. Logs hold the needle; metrics count the haystack."
```

```quiz
id: sl-schema-stability
question: "Halfway through a quarter, one service renames its `latency_ms` field to `duration_ms`. What is the consequence for observability, and what does it resemble?"
options:
  - text: "Every query and dashboard built on `latency_ms` now silently misses that service's events, because the schema is the contract; it resembles an unannounced database column rename that breaks every report built on the old name"
    correct: true
  - text: "Nothing, because JSON parsers treat field names as interchangeable"
    correct: false
  - text: "The logs become unparseable and the service stops emitting"
    correct: false
  - text: "Only new events are affected; old queries keep working because they re-read history under the new name"
    correct: false
explain: "The field names are the schema, and the schema is what every query, alert and dashboard is written against. Renaming a field is a breaking change exactly like renaming a column a report depends on: the query still runs, finds nothing under the old name, and returns a quietly wrong answer. Field names are a contract to be versioned and migrated deliberately, not wording to tidy up in passing."
```

## Practice

```task
id: sl-emit-and-query
title: "Emit structured events and answer a query grep gets wrong"
goal: |
  Work in `/home/learner/lab/obs/structured`. The setup has written `requests.tsv`, a fixed workload
  of eight requests, one per line, as `method <tab> path <tab> status <tab> latency_ms`.

  Turn that workload into structured logs and then query them:

  1. Produce `events.ndjson` with exactly one JSON object per request, every object carrying the same
     keys: `ts`, `level`, `service` (use `"api"`), `event` (use `"http_request"`), `method`, `path`,
     `status` (a number), and `latency_ms` (a number). Set `level` to `"error"` when the status is
     500 or more, otherwise `"info"`. A fixed `ts` string is fine; the timestamp's value is not what
     is being graded.
  2. Answer the question the free-text log could not: how many events are server errors (status 500 or
     more). Write just that number to `errors.txt`.

  The point of the exercise is that `errors.txt` must be derived by filtering the `status` field as a
  number, not by matching the characters `500`, because one of the successful requests has a latency
  of exactly 500ms.
folder: /home/learner/lab/obs/structured
setup: |
  mkdir -p /home/learner/lab/obs/structured
  rm -f /home/learner/lab/obs/structured/events.ndjson /home/learner/lab/obs/structured/errors.txt
  printf 'GET\t/cart\t200\t40\n' > /home/learner/lab/obs/structured/requests.tsv
  printf 'POST\t/checkout\t500\t1832\n' >> /home/learner/lab/obs/structured/requests.tsv
  printf 'GET\t/cart\t200\t55\n' >> /home/learner/lab/obs/structured/requests.tsv
  printf 'GET\t/item\t404\t12\n' >> /home/learner/lab/obs/structured/requests.tsv
  printf 'POST\t/checkout\t200\t500\n' >> /home/learner/lab/obs/structured/requests.tsv
  printf 'GET\t/cart\t503\t9\n' >> /home/learner/lab/obs/structured/requests.tsv
  printf 'GET\t/item\t200\t31\n' >> /home/learner/lab/obs/structured/requests.tsv
  printf 'DELETE\t/cart\t500\t77\n' >> /home/learner/lab/obs/structured/requests.tsv
hints:
  - "Read the TSV with a while-read loop and a tab IFS, or let awk build the JSON; either way emit one object per line and keep the keys identical on every line."
  - "`status` and `latency_ms` must be bare numbers in the JSON, not quoted strings, so a numeric comparison works later."
  - "Count errors with `jq -s 'map(select(.status >= 500)) | length' events.ndjson` -- a comparison on the field, never a match on the text 500."
checks:
  - name: "There is one event per request, eight in all"
    run: cd /home/learner/lab/obs/structured && jq -s 'length' events.ndjson
    expect: "8"
  - name: "Every event is an object carrying the required fields"
    run: cd /home/learner/lab/obs/structured && jq -s 'all(.[]; has("ts") and has("level") and has("service") and has("event") and has("method") and has("path") and has("status") and has("latency_ms"))' events.ndjson
    expect: "true"
  - name: "status and latency_ms are numbers, not strings"
    run: cd /home/learner/lab/obs/structured && jq -s 'all(.[]; (.status|type=="number") and (.latency_ms|type=="number"))' events.ndjson
    expect: "true"
  - name: "level is error exactly for the server errors"
    run: cd /home/learner/lab/obs/structured && jq -s 'all(.[]; (.status >= 500) == (.level == "error"))' events.ndjson
    expect: "true"
  - name: "The server-error count is right, and the 500ms success is not counted"
    run: cd /home/learner/lab/obs/structured && cat errors.txt
    expect: "3"
solution: |
  cd /home/learner/lab/obs/structured
  : > events.ndjson
  while IFS="$(printf '\t')" read -r method route code latency; do
    lvl=info; [ "$code" -ge 500 ] && lvl=error
    printf '{"ts":"2026-11-13T10:00:00Z","level":"%s","service":"api","event":"http_request","method":"%s","path":"%s","status":%s,"latency_ms":%s}\n' \
      "$lvl" "$method" "$route" "$code" "$latency" >> events.ndjson
  done < requests.tsv
  jq -s 'map(select(.status >= 500)) | length' events.ndjson > errors.txt
```
