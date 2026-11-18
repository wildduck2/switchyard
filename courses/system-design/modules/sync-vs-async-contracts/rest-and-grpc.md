---
id: rest-and-grpc
title: "REST and gRPC"
summary: "Two services that talk to each other synchronously -- the caller waits for the reply -- can speak REST over HTTP or gRPC over HTTP/2, and the choice is not about speed first, it is about what each one makes you agree on. REST sends self-describing JSON over a resource-shaped interface and lets the two sides evolve loosely, at the cost of a fatter, slower wire and a contract that lives in documentation. gRPC compiles a shared .proto file into typed stubs on both sides, giving a compact binary wire, streaming and a contract the compiler checks, at the cost of a build-time dependency on that shared schema. This lesson shows the same message on both wires so you can measure the size difference yourself, reads the coupling each style sets, and has you pick one for a concrete pair of services."
minutes: 30
objectives:
  - "Describe a synchronous request-response contract and why the caller is blocked until the reply or a timeout"
  - "Contrast REST (resource-oriented, self-describing JSON over HTTP) with gRPC (contract-first binary over HTTP/2) and the coupling each sets"
  - "Encode one logical message as JSON and as a protobuf wire payload and measure the size difference"
  - "Explain how each style evolves a schema without breaking existing callers, and where the compiler helps or cannot"
  - "Choose REST or gRPC for a described pair of services and defend it from latency, coupling and audience"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Encoding and Evolution (Modes of dataflow)"
    url: https://dataintensive.net/
  - title: "gRPC -- Introduction to gRPC"
    url: https://grpc.io/docs/what-is-grpc/introduction/
  - title: "Protocol Buffers -- Encoding"
    url: https://protobuf.dev/programming-guides/encoding/
resources:
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Communication Styles"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
    kind: book
  - title: "Richardson Maturity Model (Martin Fowler)"
    url: https://martinfowler.com/articles/richardsonMaturityModel.html
    kind: article
---

When one service needs something from another *right now* -- it cannot finish its own work without the
answer -- it makes a **synchronous** call: it sends a request and blocks, doing nothing useful, until a
reply comes back or a timeout fires. This is the request-response shape you already know from a function
call, stretched across a network. The stretching is the whole problem. A local call either returns or
the process dies; a remote one can also hang, arrive twice, or come back after you have given up. But
for an interaction where the caller genuinely needs the result to proceed -- *what is the price of this
item, right now, so I can show a total* -- synchronous is the honest shape, and the question becomes
which synchronous protocol to speak.

The two that dominate are **REST** and **gRPC**, and the lazy framing is "REST is simple, gRPC is
fast." That is true and almost beside the point. The real difference is what each one forces the two
services to agree on, and when. REST agrees loosely, in prose, at runtime. gRPC agrees strictly, in a
shared file, at build time. Everything else -- the wire format, the speed, the streaming -- follows from
that one difference.

```mermaid
sequenceDiagram
  participant C as Caller
  participant S as Callee
  C->>S: request (blocks here)
  Note over C: caller can do nothing<br/>until reply or timeout
  S-->>C: reply
  Note over C: unblocks, continues
```

## REST: self-describing, resource-shaped, loosely coupled

REST models the world as **resources** addressed by URLs and manipulated with a small fixed set of HTTP
verbs: `GET /items/42` reads item 42, `POST /items` creates one, `DELETE /items/42` removes it. The
body is almost always JSON, and the defining property of JSON on the wire is that it is
**self-describing**: every value carries its field name with it.

```console runnable
$ printf '{"id":7,"name":"ada","in_stock":true}'; echo
{"id":7,"name":"ada","in_stock":true}
```

A client that has never seen this service before can read that response and understand it: the keys
*are* the documentation. Nothing was compiled, no schema was shared ahead of time. That is REST's
great strength and its great cost in one property. The strength: the two services are only loosely
coupled. The server can add a `price` field tomorrow and every existing client keeps working, because
a JSON parser ignores keys it does not recognise -- this is how REST APIs evolve without a flag day.
The cost: the contract lives in documentation and in the developers' heads, not in a file a compiler
checks. If the client expects `name` and the server renames it to `title`, nothing catches that until
a request fails in production.

REST rides on HTTP/1.1 almost everywhere, which means it is human-debuggable (you can `curl` it, read
it, paste it into a bug report) and universally reachable (every language, every proxy, every browser
speaks it). You pay for that reach on the wire: the field names are repeated in every single message,
and text is bulkier than binary.

## gRPC: contract-first, binary, compiler-checked

gRPC turns the agreement around. Before either side writes code, you write the contract in a `.proto`
file -- an interface definition that names the methods, their request types and their reply types:

```proto
syntax = "proto3";

message Item {
  int32  id       = 1;
  string name     = 2;
  bool   in_stock = 3;
}

service Catalog {
  rpc GetItem(GetItemRequest) returns (Item);
}
```

The numbers after each field (`= 1`, `= 2`) are **field tags**, and they, not the names, are what goes
on the wire. You run `protoc` against this file and it generates typed client and server stubs in your
language: the client calls `catalog.GetItem(req)` like a local method and the stub handles the
serialisation, the HTTP/2 framing and the deserialisation. The contract is now a thing the compiler
enforces on both ends -- a client that asks for a field the schema does not define will not build.

Because both sides already know the schema, the wire does not need to carry the field names at all.
Each field is a tiny tag number plus its value. The same `Item` above -- `id=7`, `name="ada"` -- is
these seven bytes in protobuf's encoding: tag `08` then value `07` for the int field, tag `12` then
length `03` then the three bytes of `ada` for the string field.

```console runnable
$ printf '\010\007\022\003ada' | wc -c
7
```

gRPC runs over HTTP/2, which gives it two things REST over HTTP/1.1 does not have cheaply: real
**streaming** (a method can return a stream of messages, or take one, or both) and multiplexing (many
calls share one connection). For chatty service-to-service traffic inside your own network -- high
call volume, latency-sensitive, both ends written by your team -- that compact binary wire and typed
contract are a genuine win.

What you give up is reach and looseness. A browser cannot speak raw gRPC (it needs a proxy like
gRPC-Web). You cannot `curl` a binary frame and read it. And the tight contract that catches a rename
at build time is the same contract that makes both sides depend on the shared `.proto`: change it
carelessly -- reuse a retired field tag for a new meaning -- and you silently corrupt old clients that
still send the old meaning under that tag.

## Measure the wire yourself

The size gap between self-describing text and schema-backed binary is not a rounding error; on a
small message it is roughly threefold, and it is the same message either way. Encode `{id: 7, name:
"ada"}` as JSON and as the protobuf wire bytes, and count.

```console runnable
$ printf '{"id":7,"name":"ada"}' | wc -c
21
$ printf '\010\007\022\003ada' | wc -c
7
```

The JSON is 21 bytes, the protobuf is 7, and the difference is entirely the field names `"id"` and
`"name"` plus the punctuation that JSON repeats on every message and protobuf never sends because both
sides already hold the schema. Multiply that by millions of calls a second between two internal
services and it stops being academic. But notice what the 7 bytes cannot do: a reader who does not have
the `.proto` cannot tell you that byte `07` means an id and `ada` means a name. The compactness *is*
the coupling.

```task
id: rg-encode-both-wires
title: "Encode one message on both wires"
goal: |
  Work in `/home/learner/lab/contracts/wire`. You will encode the same logical message -- an item with
  `id` 7 and `name` "ada" -- the way REST would send it (self-describing JSON) and the way gRPC would
  send it (protobuf wire bytes), then prove the binary form is smaller because it omits the field names.

  Write three files:

  1. `json.bin`: the exact JSON object `{"id":7,"name":"ada"}` with no trailing newline.
  2. `pb.bin`: the protobuf wire bytes for the same message -- field 1 (varint) is 7, field 2
     (length-delimited) is the string `ada`. The bytes are, in octal, `\010 \007 \022 \003` followed by
     `ada`.
  3. `sizes.txt`: one line, `json|pb`, the byte count of each file separated by a pipe.

  Use `printf` so nothing adds a trailing newline, and `wc -c` for the sizes.
folder: /home/learner/lab/contracts/wire
setup: |
  mkdir -p /home/learner/lab/contracts/wire
  rm -f /home/learner/lab/contracts/wire/*.bin /home/learner/lab/contracts/wire/*.txt
hints:
  - "printf writes exactly what you give it with no newline, so `printf '{\"id\":7,\"name\":\"ada\"}' > json.bin` is the whole first file."
  - "In dash, use octal escapes, not \\x: `printf '\\010\\007\\022\\003ada' > pb.bin` writes the four tag/length/value bytes then the three letters."
  - "`wc -c < file` prints just the number; put the two numbers in one line with a pipe between them."
checks:
  - name: "the JSON form is 21 self-describing bytes"
    run: cd /home/learner/lab/contracts/wire && wc -c < json.bin | tr -d ' '
    expect: "21"
  - name: "the protobuf form is 7 bytes"
    run: cd /home/learner/lab/contracts/wire && wc -c < pb.bin | tr -d ' '
    expect: "7"
  - name: "the binary wire is smaller than the text wire"
    run: cd /home/learner/lab/contracts/wire && test $(wc -c < pb.bin) -lt $(wc -c < json.bin) && echo CONFIRMED
    expect: CONFIRMED
  - name: "sizes.txt records both counts"
    run: cd /home/learner/lab/contracts/wire && cat sizes.txt
    expect: "21|7"
solution: |
  cd /home/learner/lab/contracts/wire
  printf '{"id":7,"name":"ada"}' > json.bin
  printf '\010\007\022\003ada' > pb.bin
  printf '%s|%s\n' "$(wc -c < json.bin | tr -d ' ')" "$(wc -c < pb.bin | tr -d ' ')" > sizes.txt
```

## How each one evolves

A contract is only as good as its ability to change without a flag day, because services deploy
independently and an old client will always be talking to a new server somewhere. Both styles have a
discipline for this, and it is worth stating because it is where most real breakage happens.

REST evolves by **adding, never repurposing**. Add new fields and old clients ignore them; add new
endpoints and old clients never call them. What breaks a REST client is renaming a field it reads,
removing one, or changing a field's type or meaning. The parser's tolerance of unknown keys is the
whole mechanism, and it only protects additions.

gRPC evolves by **never reusing a field tag**. The tag numbers are the wire identity, so you may rename
a field freely (the name is not sent), but you must never give an old tag a new meaning, and you must
not change a field's type. proto3 makes unknown fields survive a round trip and makes every field
optional-by-default so a missing field reads as a zero value rather than an error. The compiler catches
the mistakes it can see at build time; the ones it cannot see -- a reused tag meaning something new --
are the ones that corrupt data silently, which is why retired tags are marked `reserved`.

```mermaid
flowchart TB
  Q{"Both ends yours,<br/>high call volume,<br/>latency-sensitive?"}
  Q -->|yes| G["gRPC<br/>typed stubs, binary/HTTP2,<br/>streaming, compiler-checked"]
  Q -->|"no: public, browsers,<br/>third parties, debuggability"| R["REST<br/>JSON/HTTP, self-describing,<br/>loose, universally reachable"]
```

## Choose for a real pair

Say which contract fits and the reasons line up almost on their own.

```command
id: rg-pick-the-style
question: "A public API that outside developers, mobile apps and browsers will call, where you want each response to be human-readable and the two sides to evolve independently without a shared build step. REST or gRPC? Answer with one word."
accept:
  - "REST"
  - "rest"
  - "a REST"
placeholder: "REST | gRPC"
explain: "Three forces all point at REST. The audience is external and includes browsers, which cannot speak raw gRPC without a proxy, while every HTTP client on earth speaks REST. You want human-readable responses for debugging and support, which is exactly JSON's self-describing nature and exactly what a binary protobuf frame is not. And you want the sides to evolve independently without sharing a compiled .proto, which is REST's loose coupling -- add fields, old clients ignore them. If instead this were two of your own internal services exchanging millions of latency-sensitive calls a second behind the firewall, the compact binary wire, typed stubs and streaming of gRPC would be the right answer, and the lost browser reach would not matter."
```

Synchronous is the right shape when the caller needs the answer to continue, and within synchronous the
choice is REST when reach, debuggability and loose evolution matter most -- public APIs, browsers, third
parties -- and gRPC when both ends are yours and you want a compact, typed, streaming wire for
high-volume internal traffic. The next lesson asks the harder question: whether the caller needs to wait
at all, and what you gain and pay by turning the request into an event nobody waits on.

```quiz
id: rg-synchronous
question: "What makes a REST or gRPC call 'synchronous', and why does it matter for the caller?"
options:
  - text: "The caller blocks after sending the request and can make no further progress until the reply arrives or a timeout fires, so the callee's availability and latency become the caller's"
    correct: true
  - text: "The call is encrypted, so it must complete before the connection closes"
    correct: false
  - text: "The request and reply use the same TCP connection, which forces them to happen in order"
    correct: false
  - text: "Synchronous means the two services share a clock and must agree on the time"
    correct: false
explain: "Synchronous request-response means the caller needs the result to continue, so it waits -- doing nothing useful -- until the reply or a timeout. The consequence is coupling in time: if the callee is slow, the caller is slow; if the callee is down, the caller's request fails. That is the correct shape when the answer is genuinely needed to proceed (a price to show a total), and it is the thing asynchronous messaging exists to avoid when it is not."
```

```quiz
id: rg-selfdescribing
question: "Why is JSON over REST called self-describing, and what does that buy and cost compared with a protobuf wire?"
options:
  - text: "Every value carries its field name, so a client needs no shared schema to read it -- buying loose coupling and debuggability, costing a bulkier wire that repeats the names on every message"
    correct: true
  - text: "JSON includes a formal schema in every response, which protobuf omits to save space"
    correct: false
  - text: "JSON is self-describing because it is compressed, so it is both smaller and readable"
    correct: false
  - text: "It means JSON validates itself, so a malformed field is rejected before it is sent"
    correct: false
explain: "Self-describing means the keys travel with the values, so anyone can read a JSON body without a compiled contract -- that is REST's loose coupling and its curl-and-read debuggability. The cost is on the wire: the field names repeat in every message and text is bulkier than binary, which is why the same small message is 21 JSON bytes and 7 protobuf bytes. Protobuf drops the names because both sides already hold the .proto, so its compactness is literally the coupling you accepted at build time."
```

```quiz
id: rg-evolve
question: "You maintain a gRPC service and need to retire a field. What is the rule that keeps old clients safe?"
options:
  - text: "Never reuse that field's tag number for a new meaning -- mark it reserved -- because the tag, not the name, is the wire identity"
    correct: true
  - text: "Rename the field, since renaming is what breaks a protobuf client"
    correct: false
  - text: "Delete the field from the .proto and rebuild; proto3 handles the rest automatically"
    correct: false
  - text: "Change the field's type to bytes so old clients can still parse it"
    correct: false
explain: "In protobuf the tag numbers are what go on the wire, so names are free to change and tags are not. If you reuse a retired tag for a new field, an old client still sending the old meaning under that tag will have it silently reinterpreted as the new field -- corruption the compiler cannot catch. Marking the tag reserved prevents anyone from reusing it. This mirrors REST's rule of add-but-never-repurpose; both styles evolve safely only by additive change over a stable identity."
```

```mistakes
- mistake: "Choosing gRPC for a public API because it is faster"
  fix: "Raw gRPC cannot be called from a browser without a proxy, cannot be curled and read, and binds every client to a shared compiled .proto. For an external audience that includes browsers and third parties, REST's universal reach, human-readable JSON and loose evolution usually matter far more than the per-call bytes. Save gRPC for internal, high-volume, both-ends-yours traffic where the compact typed wire and streaming pay off."
- mistake: "Treating REST's tolerance of unknown fields as licence to change anything"
  fix: "A JSON parser ignoring unknown keys only protects additions. Renaming a field a client reads, removing one, or changing its type or meaning all break callers, and nothing catches it until a request fails in production. Evolve a REST contract by adding fields and endpoints, never by repurposing or removing what existing clients already depend on."
- mistake: "Reusing a retired protobuf field tag for a new field"
  fix: "The tag number is the wire identity, so an old client still sending the old meaning under that tag will have it silently decoded as the new field. The compiler cannot see this. Mark retired tags reserved and only ever assign fresh numbers, so old and new messages can never collide on a tag."
- mistake: "Assuming synchronous is free because the code reads like a local call"
  fix: "A blocking call across the network makes the callee's latency and availability your own: if it is slow you are slow, if it is down your request fails, and a lost reply can look identical to a lost request. Synchronous is right when you truly need the answer to continue; when you do not, an event the caller does not wait on removes that coupling, which is the next lesson."
```
