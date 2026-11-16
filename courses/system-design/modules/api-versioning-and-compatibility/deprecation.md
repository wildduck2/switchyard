---
id: deprecation
title: "Deprecation"
summary: "Adding to an API is easy; the hard half of versioning is taking something away without breaking the clients that still use it. This lesson is about retiring a field the right way: announcing it with a machine-readable signal and a sunset date, giving clients a real window to move, and -- the part people skip -- removing it only when the evidence says no client still reads it, never on a calendar alone. It covers the Deprecation and Sunset response headers, builds the monitor-then-remove loop, and ends by migrating a client, retiring the old field, and proving on captured evidence that the migrated client kept working when the field went."
minutes: 32
objectives:
  - "Explain why removal is the dangerous half of API evolution and what a deprecation window buys both sides"
  - "Signal a deprecation with the Deprecation and Sunset response headers and a Link to the successor"
  - "State the rule that a field is removed on evidence of zero use, not on the arrival of the sunset date"
  - "Migrate a client to a replacement field, then retire the old field and capture whether the client survived"
  - "Assert over the evidence that the migrated client kept working when the field was removed"
sources:
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Handling Change and Deprecation"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
  - title: "RFC 8594 -- The Sunset HTTP Header Field"
    url: https://www.rfc-editor.org/rfc/rfc8594.html
resources:
  - title: "The Deprecation HTTP Header Field (IETF draft)"
    url: https://datatracker.ietf.org/doc/draft-ietf-httpapi-deprecation-header/
    kind: reference
  - title: "Designing Data-Intensive Applications, 2nd ed -- Encoding and Evolution"
    url: https://dataintensive.net/
    kind: book
---

Every lesson so far has leaned on the same comforting fact: you can almost always add. Add a field, add
an endpoint, add a version, and old clients sail through. But an API that only ever grows becomes a
museum of every shape it has ever had, and each old shape is code you maintain, test and reason about
forever. At some point you have to take something away, and removal is the dangerous direction, because
removal is the one change no old client is forward compatible with. The field it reads is simply gone.

Deprecation is the discipline that makes removal survivable. It is not a single act of deletion; it is a
process with three phases and a gate between the last two. You **announce** that the field is going,
with a signal clients and tools can see. You **wait** -- a real window, long enough that every client
that matters has a chance to notice and move, which for a public API is months and for an internal one
might be weeks. And then you **remove** it, but only through a gate: not when the calendar says the
window closed, but when the evidence says no client still reads it. The calendar opens the window; the
evidence decides when you are allowed to act. Skipping the gate -- deleting on the sunset date because
the date arrived, without checking who is still calling -- is the single most common way a careful
deprecation still breaks production.

```mermaid
stateDiagram-v2
  [*] --> Active
  Active --> Announced: add replacement,<br/>send Deprecation + Sunset
  Announced --> Draining: clients migrate<br/>(watch the usage)
  Draining --> Removed: gate -- evidence of<br/>zero use, then delete
  Draining --> Draining: still in use?<br/>keep waiting
  Removed --> [*]
```

## The signal: Deprecation and Sunset

A deprecation nobody can see is just a plan in your head. The point of announcing is to put the signal
somewhere a client's tooling can read it automatically, so a team learns their integration is on borrowed
time from a response header rather than from a changelog they never read. Two standard headers carry this.
The `Sunset` header (RFC 8594) names the date after which the resource or field may stop working. The
`Deprecation` header (an IETF draft, widely used ahead of ratification) marks the thing as deprecated now.
A `Link` header with `rel="successor-version"` or `rel="deprecation"` points at the replacement or the
documentation, so the signal is not just "this is going" but "go here instead."

Stand up a service that serves an item with an old `name` field and a new `full_name` field, and attaches
the deprecation signal to the response:

```console runnable
$ docker network create dep
947c07a000e8b9dd0ccded3bd1f8f951e425a8436b82fbebce272e04840bf0b2
$ docker run -d --name api --network dep nginx:alpine
28e036fa29807e74169908527b5b43e416ca2b8b898439c180aa50a24dbdc0dc
$ wait-for --timeout 30 -- docker exec api wget -q -O- http://localhost/
```

```console runnable
$ docker exec -i api sh -c 'cat > /etc/nginx/conf.d/default.conf' <<'NG'
server {
  listen 80;
  listen [::]:80;
  default_type application/json;
  location = /item {
    add_header Deprecation "true" always;
    add_header Sunset "Wed, 31 Dec 2025 23:59:59 GMT" always;
    add_header Link "</v2/item>; rel=\"successor-version\"" always;
    return 200 '{"name":"ada","full_name":"ada"}';
  }
}
NG
$ docker exec api nginx -s reload
2026/11/13 23:32:58 [notice] 45#45: signal process started
```

Read the response with its headers (`wget -S` prints them), and the signal is right there on the wire for
any client or gateway to act on:

```console runnable
$ docker exec api wget -q -S -O- http://localhost/item 2>&1; echo
  HTTP/1.1 200 OK
  Server: nginx/1.31.8
  Date: Fri, 13 Nov 2026 23:32:58 GMT
  Content-Type: application/json
  Content-Length: 32
  Connection: close
  Deprecation: true
  Sunset: Wed, 31 Dec 2025 23:59:59 GMT
  Link: </v2/item>; rel="successor-version"

{"name":"ada","full_name":"ada"}
```

The `Deprecation: true` and `Sunset:` lines are the announcement; the `Link:` line is the exit. A good
client logs a warning when it sees `Deprecation` on a response, which is how a team on the old field finds
out before the field vanishes. Tear this down; the real work is not the header.

```console runnable
$ docker rm -f api
api
$ docker network rm dep
dep
```

## Remove on evidence, not on the calendar

Here is the part that separates a deprecation that works from one that merely looks responsible. The
sunset date is a promise about the *earliest* you may remove the field, not an instruction to remove it
then. Between announcement and removal you **watch who is still using the old field**, and you remove it
only when that number reaches zero. This is the same capture-and-assert discipline the whole course runs
on: the set of clients calling you right now is transient and unknowable from any single vantage point, so
you record each use as it happens and assert an invariant -- *zero reads of the old field* -- over the
record before you act.

Build the service as a static file so you can retire the field with one overwrite, and a client that
starts out reading the old field:

```console runnable
$ docker network create window
1f57879a15b135c36e02c0f0e446e485b661867c9d23af20ee4ed86744a4ace2
$ docker run -d --name api --network window -w /www alpine:3.21 \
    sh -c 'echo "{\"name\":\"ada\",\"full_name\":\"ada\"}" > item && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
4c084997200d40088784d2604bc7067a44a6dd6af4b6c93ceb4b0e68c05cd3a5
$ docker run -d --name app --network window alpine:3.21 tail -f /dev/null
2066cb674c8d9a07f5797019b9a4589b4ab6089c70f0cfb90fe5f1c1dd12ffce
$ wait-for --timeout 30 -- docker exec app wget -q -T 2 -O- http://api/item
```

During the window, instrument each client read to record which field it used. Start the evidence fresh,
and record the client while it is still on the old field:

```console runnable
$ : > /tmp/evidence.jsonl
$ docker exec app wget -q -O- http://api/item | grep -q '"name"' && cap use field=name
```

The gate asks a single question: is anyone still on the old field? While the answer is yes, you wait --
and this is the assertion that tells you *not* to remove it yet:

```console runnable
$ assert-evidence use --where field=name --min 1 && echo "STILL IN USE -- do not remove"
assert-evidence ok: event=use where=field=name matches=1
STILL IN USE -- do not remove
```

Now migrate the client to the replacement field. In a real system this is the client team deploying a
build that reads `full_name` instead of `name`; here it is the same client reading the new key. Record the
migrated read under a fresh evidence file so the window reflects the world *after* migration:

```console runnable
$ : > /tmp/evidence.jsonl
$ docker exec app wget -q -O- http://api/item | grep -q '"full_name"' && cap use field=full_name
```

Ask the gate again. This time no record reads the old field, and *that* -- not a date -- is the signal
that you are clear to remove it:

```console runnable
$ assert-evidence use --where field=name --count 0 && echo "ZERO on old field -- safe to remove"
assert-evidence ok: event=use where=field=name matches=0
ZERO on old field -- safe to remove
```

Sunset the field: overwrite the served body to drop `name`, keeping `full_name`. `httpd` serves the file
fresh each request, so the change is live immediately:

```console runnable
$ docker exec api sh -c 'echo "{\"full_name\":\"ada\"}" > /www/item'
```

And prove the thing the whole process exists to guarantee: the migrated client, reading `full_name`, still
gets its value now that `name` is gone. Capture the outcome and assert it:

```console runnable
$ : > /tmp/evidence.jsonl
$ docker exec app wget -q -O- http://api/item | grep -q '"full_name"' && cap after ok=1 || cap after ok=0
$ assert-evidence after --where ok=1 && echo "migrated client survived the removal"
assert-evidence ok: event=after where=ok=1 matches=1
migrated client survived the removal
```

The field went and nothing broke, because you did not remove it on the day the window closed -- you
removed it once the evidence showed the window was empty. Had a client still been on `name`, the gate
would have told you to wait, and removing anyway would have broken it the instant the overwrite landed.

```console runnable
$ docker rm -f api app
api
app
$ docker network rm window
window
```

```task
id: dep-retire-a-field
title: "Retire a field and prove nothing broke"
goal: |
  The setup has started a static service `api` serving `{"name":"ada","full_name":"ada"}` at
  `http://api/item`, a client container `app`, and truncated `/tmp/evidence.jsonl`. The `name` field is
  deprecated and `full_name` replaces it. Carry out the removal safely and prove the client survived it.

  1. Migrate the client: have `app` read `/item` and the replacement field `full_name`, and capture the
     event `migrate` with `field=full_name` and `ok=1` if a `full_name` value is present (`ok=0` if not).
  2. Sunset the field: overwrite the served body so it becomes `{"full_name":"ada"}` -- the deprecated
     `name` field removed, `full_name` kept.
  3. Prove no client broke: have `app` read `full_name` again now that `name` is gone, and capture the
     event `after` with `ok=1` if it still gets a value (`ok=0` if not).

  The result of each read is a fact about a transient response, so capture it with `cap` rather than
  letting a check race the service. The invariants the checks assert: the client was migrated to the new
  field, the migrated client still worked after the removal, and the old field is actually gone from the
  response.
folder: /home/learner/lab/deprecation
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /home/learner/lab/deprecation
  docker rm -f api app >/dev/null 2>&1 || true
  docker network rm window >/dev/null 2>&1 || true
  docker network create window >/dev/null
  docker run -d --name api --network window -w /www alpine:3.21 \
    sh -c 'echo "{\"name\":\"ada\",\"full_name\":\"ada\"}" > item && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name app --network window alpine:3.21 tail -f /dev/null >/dev/null
  wait-for --timeout 30 -- docker exec app wget -q -T 2 -O- http://api/item
hints:
  - "Migrate: `docker exec app wget -q -O- http://api/item | grep -q '\"full_name\"' && cap migrate field=full_name ok=1 || cap migrate field=full_name ok=0`."
  - "Sunset: `docker exec api sh -c 'echo \"{\\\"full_name\\\":\\\"ada\\\"}\" > /www/item'`; httpd serves the file fresh each request, so no restart is needed."
  - "After removal, repeat the client read and capture the `after` event; it should still find full_name and record ok=1."
  - "The live check greps the served body for the old field and expects it to be gone."
checks:
  - name: "the client was migrated to the new field"
    run: assert-evidence migrate --where field=full_name --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the migrated client still worked after the field was removed"
    run: assert-evidence after --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the deprecated field is gone from the response"
    run: docker exec api wget -q -O- http://api/item | grep -q '"name"' && echo PRESENT || echo GONE
    expect: GONE
    within: 15
  - name: "the replacement field is still served"
    run: docker exec api wget -q -O- http://api/item | grep -q '"full_name"' && echo PRESENT || echo GONE
    expect: PRESENT
    within: 15
solution: |
  docker exec app wget -q -O- http://api/item | grep -q '"full_name"' && cap migrate field=full_name ok=1 || cap migrate field=full_name ok=0
  docker exec api sh -c 'echo "{\"full_name\":\"ada\"}" > /www/item'
  docker exec app wget -q -O- http://api/item | grep -q '"full_name"' && cap after ok=1 || cap after ok=0
```

Deprecation closes the loop the module opened. Versioning let you change a contract without breaking
clients; breaking-versus-non-breaking told you when a change needs that machinery at all; and deprecation
is how you finally shrink the contract back down, retiring the old shapes so the museum does not grow
without bound. The thread through all three is the same one that runs through the whole course: you cannot
see the global state -- who is calling you, with which version, right now -- from any single place, so you
do not guess and you do not trust a calendar. You announce, you watch, you capture what the clients
actually did, and you act on the evidence.

```quiz
id: dep-gate
question: "Your deprecation window's sunset date has arrived. What determines whether you actually remove the field now?"
options:
  - text: "Evidence that no client still reads it -- the date is the earliest you may remove it, but the gate is zero observed use, not the calendar"
    correct: true
  - text: "The date itself: the window was announced, so removing on the sunset date is by definition safe"
    correct: false
  - text: "Whether a majority of clients have migrated; a few stragglers can be broken safely"
    correct: false
  - text: "Whether the replacement field has existed for longer than the old one"
    correct: false
explain: "The sunset date is a promise about the earliest you may act, not an instruction to delete on that day. A client that never got the message is still calling, and the overwrite that removes the field breaks it the instant it lands regardless of what the calendar says. So the date opens the window and the evidence closes it: you watch who still reads the old field and remove it only when that count is zero. Removing on the date without checking usage is the classic way a careful-looking deprecation still pages someone, and 'a few stragglers' are exactly the clients a contract promised not to break."
```

```quiz
id: dep-headers
question: "What do the Deprecation and Sunset response headers each tell a client, and why put the signal in a header at all?"
options:
  - text: "Deprecation marks the field as deprecated now and Sunset names the date it may stop working; a header is machine-readable, so a client or gateway can log or alert automatically instead of relying on humans reading a changelog"
    correct: true
  - text: "Deprecation removes the field immediately and Sunset restores it; they are a toggle pair"
    correct: false
  - text: "Both are request headers the client sends to ask the server to keep the old field alive"
    correct: false
  - text: "They encrypt the deprecated field so only migrated clients can read it"
    correct: false
explain: "Deprecation: true says the resource or field is deprecated as of now; Sunset (RFC 8594) carries the date after which it may stop working; and a Link with rel=successor-version points at the replacement. They are response headers because the whole problem is that you cannot make every client team read your changelog -- but their tooling reads every response, so a header turns 'this is going away' into something a client library can log as a warning or a gateway can alert on. That automatic visibility is what gives the window a chance to actually drain before you reach the removal gate."
```

```quiz
id: dep-capture
question: "During the window you record each client read of the old field to evidence and assert on it before removing. Why not just check live whether the field is still being read at the moment you delete?"
options:
  - text: "The set of clients calling you is transient and not visible from any single instant, so a live check races reality; capturing uses over a window and asserting zero against the record is a stable basis for the removal decision"
    correct: true
  - text: "A live check is slower than reading the evidence file, so it would delay the deletion"
    correct: false
  - text: "Live checks cannot run docker commands, so they cannot observe real traffic"
    correct: false
  - text: "The evidence file automatically blocks the deletion until it is safe, so no check is needed"
    correct: false
explain: "Who is calling you right now is exactly the kind of global, time-varying fact that no single node can observe at one instant -- a client that calls once an hour is invisible to a check you run at the wrong second. So you do the same thing every lab in this course does: capture each use as it happens over a real window, building a stable record, then assert the invariant -- zero reads of the old field -- against that record before you act. The decision rests on accumulated evidence, not on a lucky snapshot, which is the only honest way to answer 'is anyone still using this?' across a distributed set of clients you do not control."
```

```mistakes
- mistake: "Removing a field on the sunset date because the date arrived"
  fix: "The sunset date is the earliest you may remove the field, not a command to remove it then. A client that never saw the announcement is still calling, and the deletion breaks it immediately. Gate the removal on evidence of zero use, not on the calendar: watch who still reads the old field and act only when that count reaches zero."
- mistake: "Announcing a deprecation only in a changelog or email"
  fix: "The teams you most need to reach are the ones not reading your changelog. Put the signal where their tooling will see it automatically: Deprecation and Sunset response headers and a Link to the successor. A client library can then log a warning on every deprecated response, which is how a team on the old field learns before it vanishes rather than after."
- mistake: "Deprecating and removing in one step, with no window"
  fix: "Removal is the one change no old client survives, so collapsing announce, wait and remove into a single deploy is just a breaking change with a polite name. Add the replacement first, signal the deprecation, give clients a real window to migrate, and only then -- on evidence -- remove the old field. Expand, drain, contract."
- mistake: "Judging the window drained by a single live observation of traffic"
  fix: "Who is calling you is time-varying and invisible from any one instant; a client that calls rarely will not show up in a snapshot. Capture each use of the old field over a real window and assert zero against the accumulated record before removing, the same capture-then-assert discipline every chaos and correctness lab in the course uses."
```
