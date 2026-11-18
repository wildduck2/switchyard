---
id: breaking-vs-nonbreaking
title: "Breaking vs non-breaking"
summary: "Versioning is expensive, so the cheapest change is the one that needs no new version at all -- a change every existing client survives. This lesson draws the line between a breaking change and a non-breaking one, in the only terms that matter: what an old client does when it meets the new response. It names the two directions of compatibility, gives you the short list of changes that are safe and the shorter list of the same changes done the wrong way, and then rolls out one additive change and one rename against the same old client, capturing which one kept the client working and which one broke it. The verdict is read off the captured evidence, not off an opinion about the schema."
minutes: 32
objectives:
  - "Define backward and forward compatibility and say which one a server adding a field needs from its clients"
  - "Classify common changes -- add a field, remove one, rename one, change a type, tighten validation -- as breaking or not"
  - "State the one test that settles it: what does an existing client do when it reads the new response"
  - "Roll out a non-breaking additive change and a breaking rename against the same old client and capture each outcome"
  - "Assert over the evidence that the additive change kept the client working and the rename broke it"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Encoding and Evolution (compatibility)"
    url: https://dataintensive.net/
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Handling Change"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
resources:
  - title: "Protocol Buffers -- Updating a message type"
    url: https://protobuf.dev/programming-guides/proto3/
    kind: reference
  - title: "Stripe -- API upgrades and backward compatibility"
    url: https://docs.stripe.com/upgrades
    kind: reference
---

The last lesson said versioning is the machinery for a change an old client cannot survive, and that
running two versions at once is expensive. The direct consequence is that the best change is the one that
needs no new version -- a change you can ship in place because every existing client keeps working across
it. So the first skill is not rolling out a new version; it is telling, before you ship anything, whether
this particular change even requires one. That is the breaking-versus-non-breaking question, and people
get it wrong because they ask it about the schema (does the JSON look different?) when the only question
that matters is about the client (does the old client still work?).

Two words make this precise. **Backward compatible** means new code can read data written by old code --
a new server understands an old client's requests. **Forward compatible** means old code can read data
written by new code -- an old client understands a new server's responses. They point in opposite
directions, and the one that bites you on a response is forward compatibility, because the old client is
the code you cannot change: it is already deployed, maybe already in an app store, and it is going to read
your new response with its old expectations. A change is non-breaking exactly when old clients are
forward compatible with it -- when they can read the new response without noticing anything they cannot
handle.

```mermaid
flowchart LR
  N["new server writes<br/>the new response shape"]
  N -->|"old client, unchanged,<br/>reads the new response"| Q{"can it still<br/>do its job?"}
  Q -->|yes| NB["non-breaking<br/>(forward compatible)<br/>ship it in place"]
  Q -->|no| B["breaking<br/>needs a new version"]
```

## The line, change by change

The list is short and worth memorising, because most arguments about an API change are really this list
misremembered.

**Adding an optional field to a response is non-breaking.** An old client reading JSON ignores keys it
does not know; an old Protobuf reader skips tags it was not compiled for. The new data is simply not seen,
and not seeing it is fine, because the client never needed it. This is the single most useful fact in API
evolution: you can almost always *add*.

**Adding a new endpoint, or a new optional request parameter, is non-breaking.** Nobody is calling the
endpoint yet, and a parameter the old client omits must have a default that reproduces the old behaviour,
or it was never optional.

**Removing a field, renaming a field, or changing a field's type is breaking.** The old client reads
`name` and it is gone, or it is now called `title`, or it used to be a string and is now an object -- and
the client's code that did `response.name.toUpperCase()` throws, or quietly produces garbage, which is
worse. A rename is the trap that looks innocent: to you it is the same value with a nicer name; to the old
client it is a field that vanished and a field that appeared, which is a removal and an addition, and the
removal is the half that breaks.

**Making an optional field required, or tightening validation, is breaking** -- on the request side this
time. A client that used to omit a field, or send a value your new rule rejects, starts getting errors
for requests that worked yesterday. **Adding a new value to an enum** is the subtle one: it is
non-breaking only if every client was written to tolerate values it does not recognise, and most are not,
so a client with a `switch` that has no `default` branch will fall through on your new status and
misbehave. **Changing an error code or an HTTP status** for an existing condition is breaking, because
clients branch on those.

The test that settles every case is the same: *take an existing client, show it the new response or give
it the new rule, and see if it still does its job.* If yes, non-breaking, ship it in place. If no, it
needs a new version. The schema's appearance is irrelevant; the client's behaviour is the whole answer.

## Roll out one of each against the same client

Stand up a service and a client that reads one field, then do two rollouts against that unchanged client:
an additive change, then a rename. The service serves an item; the client is an old reader that pulls the
`name` field out of the response and needs it to work. This models the real situation exactly -- the
server changes, the client does not.

```console runnable
$ docker network create compat
10c7513ee255e7996204732beb52888afa27b42e5b084ce8a324a96df848a4cb
$ docker run -d --name svc --network compat -w /www alpine:3.21 \
    sh -c 'echo "{\"name\":\"ada\"}" > item && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
58c09c3f9b552aec83002d75340966780e24c38e44ea4352e029fe97a05463be
$ docker run -d --name app --network compat alpine:3.21 tail -f /dev/null
b6aab3b91c0f95cb316b08cc684d0aec0f901013017aa63257e57cc26973bd00
$ wait-for --timeout 30 -- docker exec app wget -q -T 2 -O- http://svc/item
```

The old client's job is to read `name`. With the original response it works:

```console runnable
$ docker exec app wget -q -O- http://svc/item | grep -o '"name":"[^"]*"'
"name":"ada"
```

Now the **additive** rollout: the server adds a `price` field. This is the change you hope most of yours
are. Overwrite the served body -- `httpd` serves the file fresh on each request, so there is no reload:

```console runnable
$ docker exec svc sh -c 'echo "{\"name\":\"ada\",\"price\":10}" > /www/item'
$ docker exec app wget -q -O- http://svc/item | grep -o '"name":"[^"]*"'
"name":"ada"
```

The old client still finds `name`. It never looks at `price`, so the new field is invisible to it, and the
change ships in place with no version bump. That is forward compatibility doing its job: old code read new
data and did not trip.

Now the **breaking** rollout: the server renames `name` to `title`. To you it is the same value; to the
old client the field it reads is simply gone:

```console runnable
$ docker exec svc sh -c 'echo "{\"title\":\"ada\",\"price\":10}" > /www/item'
$ docker exec app wget -q -O- http://svc/item | grep -o '"name":"[^"]*"'
```

Nothing. The client's extraction finds no `name` and comes back empty -- in a real client that is the line
after it, `name.trim()`, throwing on a missing value. The rename looked like a cosmetic improvement and it
is a contract break, which is why it belongs behind a new version (`/v2/item` returning `title`) while
`/v1/item` keeps returning `name` for the client that still needs it.

Because which rollout broke the client is a fact about a transient response, capture each outcome as it
happens and assert the invariant over the record, the way every lab in this course does.

```task
id: bnb-two-rollouts
title: "Ship one safe change and one that breaks"
goal: |
  The setup has started a service `svc` serving `{"name":"ada"}` at `http://svc/item`, a client
  container `app`, and truncated `/tmp/evidence.jsonl`. The old client's job is to read the `name`
  field out of the response; it cannot be changed.

  Perform two rollouts against that unchanged client and capture what the client saw each time.

  1. Additive rollout: overwrite the served body so it becomes `{"name":"ada","price":10}` (add a
     `price` field, keep `name`). Then have the client fetch `/item` and check whether it can still find
     a `name` field. Capture the event `read` with `stage=add` and `ok=1` if `name` is present, `ok=0`
     if not.
  2. Breaking rollout: overwrite the served body so it becomes `{"title":"ada","price":10}` (rename
     `name` to `title`). Then have the client fetch `/item` and check for `name` again. Capture the
     event `read` with `stage=rename` and `ok=1` if `name` is present, `ok=0` if not.

  The outcome is a fact about each transient response, so capture it with `cap` rather than letting a
  check race the live service. The invariants the checks assert: the additive change kept the client
  working (`stage=add` saw `ok=1`) and the rename broke it (`stage=rename` saw `ok=0`).
folder: /home/learner/lab/compat
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /home/learner/lab/compat
  docker rm -f svc app >/dev/null 2>&1 || true
  docker network rm compat >/dev/null 2>&1 || true
  docker network create compat >/dev/null
  docker run -d --name svc --network compat -w /www alpine:3.21 \
    sh -c 'echo "{\"name\":\"ada\"}" > item && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name app --network compat alpine:3.21 tail -f /dev/null >/dev/null
  wait-for --timeout 30 -- docker exec app wget -q -T 2 -O- http://svc/item
hints:
  - "Overwrite the body with `docker exec svc sh -c 'echo \"{...}\" > /www/item'`; httpd serves the file fresh each request, so no reload is needed."
  - "The client's check is a grep: `docker exec app wget -q -O- http://svc/item | grep -q '\"name\"' && cap read stage=add ok=1 || cap read stage=add ok=0`."
  - "Do the additive rollout and its capture first, then the rename rollout and its capture, so both events land in the evidence file."
  - "assert-evidence read --where stage=add --where ok=1 confirms the safe change; --where stage=rename --where ok=0 confirms the break."
checks:
  - name: "the additive change kept the old client working"
    run: assert-evidence read --where stage=add --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the rename broke the old client"
    run: assert-evidence read --where stage=rename --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "exactly two rollouts were recorded"
    run: assert-evidence read --count 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  docker exec svc sh -c 'echo "{\"name\":\"ada\",\"price\":10}" > /www/item'
  docker exec app wget -q -O- http://svc/item | grep -q '"name"' && cap read stage=add ok=1 || cap read stage=add ok=0
  docker exec svc sh -c 'echo "{\"title\":\"ada\",\"price\":10}" > /www/item'
  docker exec app wget -q -O- http://svc/item | grep -q '"name"' && cap read stage=rename ok=1 || cap read stage=rename ok=0
```

```console runnable
$ docker rm -f svc app
svc
app
$ docker network rm compat
compat
```

## Rolling out the safe one safely

Even a non-breaking change deserves a shape, because "I only added a field" still goes to production and
can still be wrong. The discipline has a name -- **expand and contract**, sometimes called parallel change
-- and it is the same move whether the change is additive now or breaking later. You *expand*: add the new
thing (the new field, the new endpoint) while the old thing keeps working, and deploy that. Both now coexist,
and because the change was additive, every client is fine -- old ones ignore the new field, new ones start
using it. You let that soak. Then, much later and only for a genuinely breaking change, you *contract*:
once no client depends on the old thing anymore -- which you prove with evidence, not hope, in the
deprecation lesson -- you remove it.

For a purely additive change the contract step never comes; you expand and you are done. The value of
thinking in expand/contract even then is that it forces the question the additive-change optimist skips:
*is this actually additive, or is it a rename I am telling myself is an addition?* A rename is an expand
(add `title`) and a contract (remove `name`) collapsed into one deploy, and collapsing them is exactly
what breaks the old client. Keep them apart -- add `title`, leave `name`, deprecate `name` on a schedule --
and the breaking change becomes a sequence of non-breaking ones, which is the whole art.

```quiz
id: bnb-forward
question: "A new server starts returning an extra field in a response. Which kind of compatibility does this rely on from already-deployed clients, and what makes it safe?"
options:
  - text: "Forward compatibility: old client code must be able to read the new response, which it does because an unknown field is ignored rather than rejected"
    correct: true
  - text: "Backward compatibility: the new server must understand old requests, which is a different direction and not what an extra response field tests"
    correct: false
  - text: "Neither; adding a field is always breaking because the response bytes changed"
    correct: false
  - text: "Both equally, since any change touches both directions at once"
    correct: false
explain: "The client is the code you cannot change -- already deployed, maybe in an app store -- and it is reading a response written by newer code. Old code reading new data is the definition of forward compatibility, and it holds for an added field because JSON parsers skip unknown keys and Protobuf readers skip unknown tags. Backward compatibility is the opposite direction (new code reading old data), which is what you need on the request side when an old client calls a new server. An added response field is safe precisely because old clients are forward compatible with additions."
```

```quiz
id: bnb-rename
question: "Why is renaming a response field from `name` to `title` a breaking change even though no data was added or removed, only relabelled?"
options:
  - text: "To an old client it is two changes at once -- the field it reads (name) disappeared and a new field (title) appeared -- and the disappearance breaks the client that still reads name"
    correct: true
  - text: "It is not breaking; renaming preserves the value, so any client reading the value still gets it"
    correct: false
  - text: "It is breaking only if the new name is longer, because the response size changes"
    correct: false
  - text: "Renames are safe in JSON and only break binary formats like Protobuf"
    correct: false
explain: "A rename feels cosmetic from the server's side because the value is unchanged, but the client does not read values by identity -- it reads them by key. The old client asks for name, which is now gone, so it gets nothing (or a crash on the next line that assumed it was there). A rename is a removal plus an addition collapsed into one deploy, and the removal is the breaking half. The safe form is to keep them apart: add title, leave name in place, and retire name later on a deprecation schedule once no client reads it. In Protobuf the name is not even on the wire, which is why there a rename is free and reusing a tag number is the break."
```

```quiz
id: bnb-enum
question: "Your API adds a new value to a status enum it returns. Under what condition is that non-breaking for existing clients?"
options:
  - text: "Only if existing clients were written to tolerate status values they do not recognise; a client whose switch has no default branch will fall through on the new value and misbehave"
    correct: true
  - text: "Always, because adding to an enum is an addition and additions are never breaking"
    correct: false
  - text: "Never, because any new enum value requires a new API version"
    correct: false
  - text: "Only if the new value is numerically larger than all the existing ones"
    correct: false
explain: "Adding an enum value is the subtle case because whether it breaks depends on code you do not control. If clients handle unknown values gracefully -- a default branch, a fallback path -- the new value is just data they route to the generic handler, and it is non-breaking. But a client with an exhaustive switch and no default was written assuming the set was closed, and your new value makes it fall through with no handler. Since you usually cannot audit every client's switch statement, a genuinely new state is often safest introduced the way any risky change is: documented ahead, rolled out slowly, and watched. 'Additions are always safe' holds for fields, not for values in a set clients branch on."
```

```mistakes
- mistake: "Judging a change by how different the schema looks instead of what the old client does"
  fix: "The schema's appearance is irrelevant; the only test is whether an existing, unchanged client still does its job when it meets the new response or rule. A dramatic-looking addition can be perfectly safe and a one-character rename can be a hard break. Always ask the question about the client, never about the JSON."
- mistake: "Treating a field rename as cosmetic because the value is unchanged"
  fix: "The client reads by key, not by value, so a rename is a removal (the old key is gone) plus an addition (a new key appeared), and the removal breaks every client that still reads the old key. Keep the two halves apart: add the new field, leave the old one, and retire the old one later on a deprecation schedule, turning one breaking change into a sequence of non-breaking ones."
- mistake: "Assuming adding an enum value or tightening validation is safe because 'additions are safe'"
  fix: "Additions are safe for fields a client can ignore. A new enum value is data a client must branch on, and a client with no default branch falls through; tightening validation rejects requests that worked yesterday. Both are breaking for clients you cannot audit. Introduce a new state or a stricter rule the way you would any breaking change -- slowly, announced, and watched -- not as a quiet addition."
- mistake: "Shipping even a safe additive change without the expand/contract shape"
  fix: "Expand (add the new thing while the old keeps working) and contract (remove the old thing only once nothing depends on it) is the discipline that keeps you honest. For a purely additive change you only expand, but thinking in these terms forces the real question -- is this truly additive, or a rename I am collapsing into one deploy? Keep expand and contract as separate, soak-tested steps and breaking changes become sequences of non-breaking ones."
```
