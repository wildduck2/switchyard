---
id: versioning-strategies
title: "Versioning strategies"
summary: "An API is a promise, and the moment a second party depends on it you can no longer change it freely -- you can only change it in ways the other side survives, or you change it under a new version. This lesson lays out the three places people put the version: in the URL, in a header, and in the payload schema itself. It builds one service that answers to all three at once so you can see each on the wire, and it reads the real difference between them, which is not aesthetics but where the coupling lands: who has to know the version, who gets to ignore it, and how loudly a client is forced to care."
minutes: 30
objectives:
  - "Explain why a published API is a contract that can only change compatibly or under a new version"
  - "Describe URL, header and schema (media-type) versioning and what each one couples the client to"
  - "Reach the same service three ways -- a versioned path, a version header, and a default -- and see each on the wire"
  - "Say which strategy fits a public API, an internal service, and a long-lived document format, and why"
  - "Name the cost every versioning scheme shares: running old and new at once for as long as a client needs the old one"
sources:
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Versioning"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
  - title: "Designing Data-Intensive Applications, 2nd ed -- Encoding and Evolution"
    url: https://dataintensive.net/
resources:
  - title: "REST API versioning (Microsoft API guidelines)"
    url: https://github.com/microsoft/api-guidelines/blob/vNext/Guidelines.md
    kind: reference
  - title: "Semantic Versioning 2.0.0"
    url: https://semver.org/
    kind: reference
---

A function you own is yours to change. Rename a parameter, reorder two arguments, drop a return field --
the compiler finds every caller and you fix them in the same commit. An API that a second party depends
on is a different kind of object. The callers are not in your repository, they deploy on their own
schedule, and some of them you have never met. The instant someone else relies on your response shape,
that shape stops being code you own and becomes a **contract**, and a contract has exactly two legal
moves: change it in a way every existing client survives, or stand up a new version beside the old one
and let clients move when they are ready. There is no third move. "Just change it and tell everyone" is
the thing that pages you at 3am when a mobile app from two releases ago, which cannot be force-upgraded,
starts failing on a field you renamed.

Versioning is the machinery for the second move: giving a changed contract a name so the old one can keep
answering. The interesting question is not *whether* to version -- you will -- but *where you put the
version*, because that decision controls who is forced to know about it. There are three places, and
they sit at three different layers of the request.

```mermaid
flowchart TB
  R["one request for an item"] --> U["URL versioning<br/>GET /v2/item<br/>version in the path"]
  R --> H["header versioning<br/>GET /item<br/>X-Api-Version: 2"]
  R --> S["schema / media-type<br/>GET /item<br/>Accept: application/vnd.shop.v2+json"]
  U --> W["the wire"]
  H --> W
  S --> W
```

## URL versioning: the version is part of the address

The most common scheme, and the one you have seen on every public API, puts the version in the path:
`GET /v1/item`, `GET /v2/item`. The version is now part of the resource's address. This is blunt and it
is popular for exactly that reason: it is impossible to miss. You can paste the URL into a browser, a
bug report, a `curl` line, and the version travels with it. Routing is trivial -- a proxy sends `/v1/*`
to the old service and `/v2/*` to the new one with no inspection of headers or bodies. Caches key on the
URL for free, so `/v1/item` and `/v2/item` are already two different cache entries without you thinking
about it.

The cost is philosophical and it leaks into practice. A URL is supposed to name a *resource*, and item
42 is one resource, not two -- yet `/v1/items/42` and `/v2/items/42` are different URLs for the same
thing, so anything that dedupes or links by URL now sees double. And because the version is in the path,
a client that wants to move from v1 to v2 has to change every URL it builds, which for a client that
constructs links dynamically is more than a config flip. URL versioning is loud, and loudness is both
the feature and the bill.

## Header versioning: the version rides alongside

The second scheme keeps one URL for the resource and moves the version into a request header:
`GET /item` with `X-Api-Version: 2`, or the more REST-purist form that overloads the `Accept` header with
a custom media type, `Accept: application/vnd.shop.v2+json`. The resource has one address again, which
satisfies the people who care that a URL names a thing. The version is negotiated, the way a browser and
server negotiate language or compression, and a client that sends no version header gets a sensible
default -- usually the oldest still-supported version, so that a client written before versioning existed
keeps working untouched.

The cost of header versioning is that it is *quiet*, and quiet is the opposite of loud in every way,
good and bad. You cannot see the version by looking at the URL, so a bug report that says "GET /item
returns the wrong shape" is useless until someone asks which header was sent. Caches do not key on
arbitrary headers unless you configure them to (`Vary: X-Api-Version`), and forgetting that `Vary` is a
classic way to serve a v2 body to a v1 client out of a shared cache. And a human poking at the API in a
browser cannot set the header, so the thing is no longer trivially explorable. Header versioning trades
discoverability for a cleaner resource model.

## Schema versioning: the data carries its own shape

The third place is not in the request envelope at all -- it is inside the payload. The data format itself
carries a version, or is written so that its shape can grow without a version bump. This is the world of
the encoding-and-evolution part of the course: Protobuf field tags you never reuse, Avro reader and
writer schemas, a `"schemaVersion": 3` field at the top of a JSON document. Here the URL and the headers
do not change at all; the producer writes a record and the consumer reads it with rules that let the two
disagree about the schema and still work. A message on a queue that will be read months from now by a
consumer you have not written yet is the natural home for this: there is no request to put a header on,
only bytes at rest that must stay readable.

Schema versioning couples the two sides to a *discipline* rather than to a URL or a header: add fields,
never repurpose a tag, make new fields optional with a sensible default, and let unknown fields survive a
round trip. When that discipline holds, you often do not need a visible version at all for a long
stretch, because every change is backward and forward compatible by construction. When it is broken --
someone reuses a field tag, or makes a new field required -- no URL scheme will save you, because the
break is in the bytes.

## One service, three doors

Build a single service that answers all three ways at once, so you can watch each scheme on the wire and
see that they are three envelopes around the same decision. The service serves item data; `/v1/item` and
`/v2/item` are the URL scheme, `/item` with an `X-Api-Version` header is the header scheme, and the body
each returns carries a `shape` field so you can tell which contract answered.

```console runnable
$ docker network create ver
e88f9d92ae64833c0ac80bad721e283e2f0b0a28ed9bd3697f1eaaf2038d19dc
$ docker run -d --name api --network ver nginx:alpine
e3e4239cc6ef46918fff2f335fdffae1484e9749410be5962014cf4c93adae9d
$ wait-for --timeout 30 -- docker exec api wget -q -O- http://localhost/
```

Write the config: a `map` turns the `X-Api-Version` header into a body (the quiet, header scheme), and two
explicit paths serve the loud, URL scheme. A request with no version header falls to the `default`, which
is v1 -- the pre-versioning client keeps working.

```console runnable
$ docker exec -i api sh -c 'cat > /etc/nginx/conf.d/default.conf' <<'NG'
map $http_x_api_version $ver_body {
  default '{"shape":"v1","name":"ada"}';
  "1"     '{"shape":"v1","name":"ada"}';
  "2"     '{"shape":"v2","name":{"first":"ada"}}';
}
server {
  listen 80;
  listen [::]:80;
  default_type application/json;
  location = /v1/item { return 200 '{"shape":"v1","name":"ada"}'; }
  location = /v2/item { return 200 '{"shape":"v2","name":{"first":"ada"}}'; }
  location = /item    { return 200 $ver_body; }
}
NG
$ docker exec api nginx -s reload
2026/11/13 23:33:11 [notice] 46#46: signal process started
```

The URL scheme first. The version is in the path, visible to anyone, and the two shapes come back from
two addresses:

```console runnable
$ docker exec api wget -q -O- http://localhost/v1/item; echo
{"shape":"v1","name":"ada"}
$ docker exec api wget -q -O- http://localhost/v2/item; echo
{"shape":"v2","name":{"first":"ada"}}
```

The header scheme next. One address, `/item`, and the version rides in a header the eye cannot see in a
URL. Ask for v2 explicitly, then ask with no header at all and watch the default answer:

```console runnable
$ docker exec api wget -q -O- --header='X-Api-Version: 2' http://localhost/item; echo
{"shape":"v2","name":{"first":"ada"}}
$ docker exec api wget -q -O- http://localhost/item; echo
{"shape":"v1","name":"ada"}
```

Same server, same item, three doors. The v2 door hands back a `name` that is an object with a `first`
field where v1 handed back a flat string -- a change that is *breaking* for any client that read `name`
as a string, which is exactly why it had to happen under a new version rather than in place. The next
lesson is about telling those apart; this one is about where you wrote the "2".

```task
id: ver-three-doors
title: "Reach one service three ways"
goal: |
  The setup has started an nginx service `api` on a network `ver`, configured so that item data is
  reachable three ways: the URL scheme at `/v1/item` and `/v2/item`, and the header scheme at `/item`
  with an `X-Api-Version` header (no header falls to the v1 default). The v1 body contains
  `"shape":"v1"` and the v2 body contains `"shape":"v2"`.

  Work from inside the `api` container (use `docker exec api ...`). Make four requests and write each
  response body to a file under `/home/learner/lab/versioning`:

  1. `url_v1.txt`: the body of `GET /v1/item`.
  2. `url_v2.txt`: the body of `GET /v2/item`.
  3. `hdr_v2.txt`: the body of `GET /item` sent with the header `X-Api-Version: 2`.
  4. `hdr_default.txt`: the body of `GET /item` sent with no version header at all.

  The point to prove: the URL path and the header both select v2, and a request that names no version
  gets v1, so a client that predates versioning keeps working.
folder: /home/learner/lab/versioning
setup: |
  mkdir -p /home/learner/lab/versioning
  rm -f /home/learner/lab/versioning/*.txt
  docker rm -f api >/dev/null 2>&1 || true
  docker network rm ver >/dev/null 2>&1 || true
  docker network create ver >/dev/null
  docker run -d --name api --network ver nginx:alpine >/dev/null
  wait-for --timeout 30 -- docker exec api wget -q -O- http://localhost/
  docker exec -i api sh -c 'cat > /etc/nginx/conf.d/default.conf' <<'NG'
  map $http_x_api_version $ver_body {
    default '{"shape":"v1","name":"ada"}';
    "1"     '{"shape":"v1","name":"ada"}';
    "2"     '{"shape":"v2","name":{"first":"ada"}}';
  }
  server {
    listen 80;
    listen [::]:80;
    default_type application/json;
    location = /v1/item { return 200 '{"shape":"v1","name":"ada"}'; }
    location = /v2/item { return 200 '{"shape":"v2","name":{"first":"ada"}}'; }
    location = /item    { return 200 $ver_body; }
  }
  NG
  docker exec api nginx -s reload
  wait-for --timeout 15 -- docker exec api wget -q -O- http://localhost/v1/item
hints:
  - "Each request is `docker exec api wget -q -O- <url>` and you redirect its stdout into the file, e.g. `docker exec api wget -q -O- http://localhost/v1/item > url_v1.txt`."
  - "A request header on wget is `--header='X-Api-Version: 2'` placed before the URL."
  - "The no-header request is just the plain GET of /item; it must land on the v1 default."
checks:
  - name: "the v1 path returns the v1 shape"
    run: cd /home/learner/lab/versioning && grep -q '"shape":"v1"' url_v1.txt && echo CONFIRMED
    expect: CONFIRMED
  - name: "the v2 path returns the v2 shape"
    run: cd /home/learner/lab/versioning && grep -q '"shape":"v2"' url_v2.txt && echo CONFIRMED
    expect: CONFIRMED
  - name: "the version-2 header selects v2 on the shared path"
    run: cd /home/learner/lab/versioning && grep -q '"shape":"v2"' hdr_v2.txt && echo CONFIRMED
    expect: CONFIRMED
  - name: "a request with no version header falls to the v1 default"
    run: cd /home/learner/lab/versioning && grep -q '"shape":"v1"' hdr_default.txt && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner/lab/versioning
  docker exec api wget -q -O- http://localhost/v1/item > url_v1.txt
  docker exec api wget -q -O- http://localhost/v2/item > url_v2.txt
  docker exec api wget -q -O- --header='X-Api-Version: 2' http://localhost/item > hdr_v2.txt
  docker exec api wget -q -O- http://localhost/item > hdr_default.txt
```

```console runnable
$ docker rm -f api
api
$ docker network rm ver
ver
```

## Which one, and the cost they share

Say the strategy out loud for a concrete case and the reasons line up on their own.

```command
id: ver-pick-public
question: "You run a public API that third-party developers, mobile apps and people poking at it in a browser all call, and you want the version to be impossible to get wrong or forget in a bug report. URL, header, or schema versioning? Answer with one word."
accept:
  - "URL"
  - "url"
  - "path"
  - "URL versioning"
placeholder: "URL | header | schema"
explain: "URL versioning wins here because its one weakness -- loudness -- is exactly the virtue a public, human-facing API needs. The version is in the address, so it travels in a pasted link, a curl line and a bug report, a browser can reach it with no special header, and a proxy routes /v1 and /v2 to different backends with no inspection. The purity objection (one resource now has two URLs) matters far less than every outside developer being able to see and reach a version without instructions. If this were two of your own internal services, header versioning's cleaner resource model would be more attractive; and for bytes at rest on a queue, with no request to put a header on, schema versioning with disciplined evolution is the only one that even applies."
```

Whichever place you put the version, every scheme bills you the same way in the end, and it is worth
saying plainly because it is the cost people forget when they argue about path-versus-header. **To version
is to run two contracts at once.** The old version has to keep answering for as long as any client needs
it, which on a public API with mobile clients you cannot force-upgrade can be years. That means two code
paths, two sets of tests, two shapes of bug, and a standing decision about when you are finally allowed to
turn the old one off -- which is the deprecation lesson at the end of this module. The versioning scheme
decides who has to know about the change; it never makes the change free.

```quiz
id: ver-contract
question: "Why can a published API only be changed compatibly or under a new version, when a private function can be changed freely?"
options:
  - text: "Its callers are outside your codebase and deploy on their own schedule, so you cannot find and fix them in one commit; the response shape has become a contract that others already depend on"
    correct: true
  - text: "Published APIs are compiled to a fixed binary format that cannot be edited, unlike source functions"
    correct: false
  - text: "HTTP forbids changing a response once a URL has been used, as a protocol rule"
    correct: false
  - text: "Private functions have no versions, so any change to them is automatically compatible"
    correct: false
explain: "The difference is who the callers are and whether you control them. A private function's callers all live in your repository, so a rename is a mechanical refactor the compiler verifies. An API's callers are other teams, other companies, old mobile builds you cannot force-upgrade -- none of them in your repository and none of them deploying when you do. The instant they depend on your response shape, that shape is a contract, and a contract changes only in ways every existing holder survives, or under a new name beside the old. Versioning is the machinery for the second option."
```

```quiz
id: ver-header-cost
question: "A team moves from URL versioning to header versioning (one path, version in X-Api-Version) and a shared cache starts serving v2 bodies to v1 clients. What did they most likely forget?"
options:
  - text: "A Vary: X-Api-Version response header, so the cache keys each version separately instead of serving one cached body to every version on that URL"
    correct: true
  - text: "To put the version back in the URL, because caches cannot work with headers at all"
    correct: false
  - text: "To encrypt the header, so the cache could not read the version"
    correct: false
  - text: "To send the header as a query parameter instead, which caches always respect"
    correct: false
explain: "With the version in the URL, /v1/item and /v2/item are naturally distinct cache keys. Move the version into a header and the URL is identical for both, so a cache that keys only on the URL stores one body and hands it to everyone. Vary: X-Api-Version tells the cache the response depends on that header, so it keys per version. Forgetting Vary is the classic header-versioning bug, and it is a concrete instance of header versioning's general cost: the version is invisible to everything that does not know to look for it."
```

```quiz
id: ver-schema-home
question: "A record is written to a durable log today and will be read months from now by a consumer that has not been written yet. Which versioning strategy actually applies, and why?"
options:
  - text: "Schema versioning with disciplined evolution -- there is no request to carry a URL or header, only bytes at rest that must stay readable by a future consumer with a different schema"
    correct: true
  - text: "URL versioning, by writing the log to /v2/log so the path records the version"
    correct: false
  - text: "Header versioning, by attaching X-Api-Version to each stored record's HTTP response"
    correct: false
  - text: "None; data at rest cannot be versioned, so the format must be frozen forever"
    correct: false
explain: "URL and header versioning live in the request envelope, and there is no request here -- just bytes sitting in a log to be read later. The only version that travels with the data is the one inside the data: a schema version field, Protobuf tags you never reuse, Avro reader/writer schemas. The discipline (add fields, keep them optional, never repurpose a tag, let unknown fields survive) is what lets today's writer and next quarter's reader disagree about the schema and still exchange records. This is the encoding-and-evolution problem, and it is why schema versioning is the one scheme that works with no live endpoint at all."
```

```mistakes
- mistake: "Changing a live API in place and announcing it, instead of versioning"
  fix: "Your callers are not in your repository and do not deploy when you do; an old mobile build you cannot force-upgrade will keep sending the old shape. Change the contract only in ways every existing client survives, or stand up a new version beside the old and let clients move. 'Just tell everyone' is how a renamed field pages you at 3am."
- mistake: "Picking a versioning scheme on aesthetics (path is ugly / headers are clean)"
  fix: "The real axis is where the coupling lands. URL versioning is loud -- visible in links, bug reports and browsers, trivially routable and cacheable -- at the cost of one resource having many URLs. Header versioning is quiet -- clean resource model -- at the cost of invisibility and a Vary requirement. Schema versioning couples to a discipline instead of an endpoint and is the only one that works for data at rest. Choose by audience and by what must not be coupled, not by looks."
- mistake: "Moving the version into a header and forgetting Vary on the cache"
  fix: "A cache that keys only on the URL will serve one cached body to every version once the URL stops encoding the version. Send Vary: X-Api-Version (or the Accept media type you negotiate on) so the cache keys per version. This is the concrete form of header versioning's general cost: anything that does not know to read the header sees all versions as the same resource."
- mistake: "Thinking a versioning scheme makes the change cheap"
  fix: "Every scheme bills the same in the end: to version is to run two contracts at once, with two code paths, two test suites and two shapes of bug, for as long as any client needs the old version. The scheme decides who must know about the change; it never makes it free. Budget for the old version's lifetime and decide up front how you will eventually retire it."
```
