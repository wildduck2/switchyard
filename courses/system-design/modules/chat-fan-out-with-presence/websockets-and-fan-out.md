---
id: websockets-and-fan-out
title: "WebSockets and fan-out"
summary: "A chat system is the canonical fan-out problem: one person types one message and it must land on every other connected device, right now. The hard part is not the typing or the storing, it is the delivery -- one write turning into N pushes over N long-lived connections. This lesson separates the edge (how a single client holds an open channel: long-poll, SSE, WebSocket) from the fan-out bus behind the gateways (how one message reaches connections spread across many servers), builds the fan-out on Redis pub/sub where PUBLISH hands you the delivery count for free, and measures it: one publish, N deliveries."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain why chat is a push problem and compare the three edge transports: long-polling, Server-Sent Events and WebSockets"
  - "Separate the edge connection a client holds from the fan-out bus that reaches connections on other gateways"
  - "Build a fan-out on Redis pub/sub and read the delivery count straight off PUBLISH"
  - "Measure the fan-out: send one message and confirm it was delivered to every connected subscriber"
  - "Capture the delivery as evidence and assert the fan-out invariant rather than racing the live stream"
sources:
  - title: "System Design Interview, vol 1 -- Design a Chat System (Chapter 12)"
    url: https://bytebytego.com/
  - title: "Designing Data-Intensive Applications, 2nd ed -- Messaging and the dataflow it carries"
    url: https://dataintensive.net/
resources:
  - title: "The WebSocket Protocol (RFC 6455)"
    url: https://datatracker.ietf.org/doc/html/rfc6455
    kind: spec
  - title: "Server-Sent Events (HTML living standard)"
    url: https://html.spec.whatwg.org/multipage/server-sent-events.html
    kind: spec
  - title: "Redis Pub/Sub"
    url: https://redis.io/docs/latest/develop/interact/pubsub/
    kind: docs
---

Every system you have built in this course so far has been a pull system: a client asks, a server
answers, the connection closes. Chat breaks that model on its first requirement. When Bob sends a
message, Alice's phone did not ask for it -- it has to be told, with no request of its own in flight,
within a fraction of a second, or it is not a chat system. This is a **push** problem, and push over
the public internet is awkward, because the internet was built so that clients open connections to
servers and not the other way round. A server cannot simply dial a phone sitting behind a home
router and a carrier NAT. The whole front end of a chat system is the set of tricks for getting
around that, and the whole back end is the fan-out: turning one person's one message into a push on
every connection that should see it.

Keep those two things apart in your head, because they are different problems with different answers.
The **edge** is how a single client holds a channel open so the server can push to it. The
**fan-out** is how one message reaches every relevant connection when those connections are spread
across dozens of gateway servers. A toy chat on one machine only has the edge problem; a real one is
mostly the fan-out problem, and that is the one this capstone is built around.

## The edge: three ways to hold the channel open

Since the server cannot dial the client, the client opens a long-lived channel and the server pushes
down it. There are three ways to do that, and they are a progression, each fixing the previous one's
worst cost.

```mermaid
flowchart TB
  subgraph LP["Long-polling"]
    A1["client: GET /messages"] --> A2["server holds the request<br/>until a message or a timeout"]
    A2 --> A3["reply, then client<br/>immediately GETs again"]
  end
  subgraph SSE["Server-Sent Events"]
    B1["client: GET /stream"] --> B2["one response that never ends;<br/>server writes 'data: ...' lines"]
    B2 --> B3["server to client only,<br/>auto-reconnect built in"]
  end
  subgraph WS["WebSocket"]
    C1["client: HTTP Upgrade"] --> C2["one TCP connection,<br/>full-duplex frames"]
    C2 --> C3["both directions, low overhead<br/>per message"]
  end
```

**Long-polling** is the lowest common denominator: the client makes an ordinary HTTP request and the
server simply does not answer it until there is something to send or a timeout fires, then the client
asks again at once. It works through every proxy and firewall because it is just HTTP, but every
message or timeout costs a fresh request with fresh headers, and there is always a small window
between one poll ending and the next beginning where the client is not listening.

**Server-Sent Events** (SSE) is one HTTP response that never finishes. The server sets
`Content-Type: text/event-stream` and writes `data:` lines down the open body forever; the browser's
`EventSource` reads them as they arrive and reconnects on its own if the stream drops. It is a single
connection, far cheaper than re-polling, and dead simple -- but it is **one-directional**, server to
client only, so the client still sends messages with ordinary POSTs. For a feed of notifications that
is perfect; for chat it means the uplink and the downlink are different mechanisms.

**WebSockets** (RFC 6455) is the real answer for chat. The client sends an HTTP request with an
`Upgrade: websocket` header, the server agrees, and from that moment the same TCP connection carries
lightweight framed messages in **both** directions with a few bytes of overhead each. One connection,
full-duplex, long-lived: Alice's phone holds one WebSocket to a gateway and both her sends and the
messages pushed to her travel over it. The cost is operational -- a stateful connection that a load
balancer must keep pinned to one gateway, and a gateway that now holds tens of thousands of open
sockets instead of handling a request and forgetting it.

The choice is not really about the protocol's features; it is about who you must support and what you
are willing to operate. Pick WebSocket when you control the client and need a true two-way channel,
SSE when the flow is mostly server-to-client and you want simplicity, and long-polling only as the
fallback for a client that can do nothing else.

## The fan-out: one message, many connections, many gateways

Now the part the edge choice does not solve. A chat room has a thousand members online. Their
WebSockets do not all land on the same gateway -- a load balancer spread them across twenty gateways,
because no single box holds a thousand... or a million... connections for a large room. So when Bob's
message arrives at *his* gateway, that gateway holds maybe fifty of the room's connections. The other
nine hundred and fifty are on nineteen other gateways that have never heard of Bob's message. Pushing
to the fifty it holds is easy; reaching the other nineteen gateways is the fan-out problem.

The answer is a **bus** behind the gateways that every gateway subscribes to. Bob's gateway does not
try to find the other gateways; it publishes the message to a channel for the room, and every gateway
subscribed to that channel receives a copy and pushes it down whichever of the room's connections it
happens to hold. One publish, N gateways notified, each gateway fanning out to its own local
connections. The bus turns an N-gateway coordination problem into a single publish.

```mermaid
flowchart TB
  B["Bob's client"] -->|WebSocket| G0["gateway 0<br/>(holds 50 conns)"]
  G0 -->|PUBLISH room:42| BUS[("fan-out bus<br/>channel room:42")]
  BUS --> G0b["gateway 0"]
  BUS --> G1["gateway 1<br/>(holds 50 conns)"]
  BUS --> G2["gateway 2<br/>(holds 50 conns)"]
  G0b -->|push| C0["its local connections"]
  G1 -->|push| C1["its local connections"]
  G2 -->|push| C2["its local connections"]
```

Redis pub/sub is the classic bus for exactly this, and it has a property that makes it a gift for a
lab: `PUBLISH channel message` returns **the number of subscribers that received the message**. That
return value is the fan-out, measured by the broker itself. In a real deployment each subscriber is a
gateway; in this lesson each subscriber stands in for one connected client, so the count PUBLISH
returns is the number of deliveries -- the exact quantity a chat system lives or dies by.

## Build the fan-out and measure it

Bring up the bus and six subscribers, each one standing in for a connected client holding an open
channel. Start Redis with protected mode off so the other containers can reach it on the lab network,
and **wait for readiness** instead of sleeping.

```console runnable
$ docker network create chat
e39b20e5bd54f8c570c54c84075912730bf3ad3f7661f9b7c96a5a7d8493ea70
$ docker run -d --name bus --network chat redis:7-alpine redis-server --protected-mode no
566ab8f6a33e1ce537b13aca709e38e91457618e1a71d8eb9c5f2c12ac063737
$ wait-for --timeout 30 -- docker exec bus redis-cli ping
```

Each subscriber opens a subscription to the room channel and writes whatever arrives into its own
inbox file -- this is the stand-in for a gateway pushing down a WebSocket:

```console runnable
$ for i in 1 2 3 4 5 6; do \
    docker run -d --name sub$i --network chat redis:7-alpine tail -f /dev/null; \
    docker exec -d sub$i sh -c 'redis-cli -h bus subscribe room > /tmp/inbox.log 2>&1'; \
  done
ac835c67c53b44fb009fd1712b5357c67efba9a5c80d5b0b7b87fccac2444aa3
7b555a9406f80b132f479b723b041e8f93361c5af9e4e81da479dc78ede105ea
afed91d7f1ce897721d40b4f43b27b9b0160bd771e02d073d71ec7c463fcef89
5ab85d9830bb44bdbaaffa7fe63e862816f3de09ebdb4067bdab2256803a5eae
50eb45eddd8428ca0fd692a238fa1f3a2ae5891de67577f4b113b13ad537a390
10961b2b09fce806d6290650744402a5fcfbe4ad6e0122731e5aec52307f4e36
```

Do not assume the subscriptions are live yet; a message published before a subscriber has finished
subscribing is simply not delivered to it (Redis pub/sub has no backlog -- that limitation is the
subject of the next part's durability discussion). Wait until a publish reaches all six:

```console runnable
$ wait-for --timeout 20 -- sh -c '[ "$(docker exec bus redis-cli publish room _ready)" -ge 6 ]'
wait-for: timed out after 20s waiting for: sh -c [ "$(docker exec bus redis-cli publish room _ready)" -ge 6 ]
--- last attempt ---
6: 1: [: missing ]
```

Now the measured send. One publish, and the broker tells you how many connections it reached:

```console runnable
$ docker exec bus redis-cli publish room "hello everyone"
6
```

That number is the fan-out: one write became six deliveries. Confirm it end to end by reading it out
of an actual inbox -- the message really arrived on the far side of a subscription, exactly as it
would arrive on a phone:

```console runnable
$ docker exec sub3 grep -c "hello everyone" /tmp/inbox.log
1
```

The fan-out **ratio** is the whole scaling story of chat in one number. A one-to-one direct message
fans out to one other connection. A thousand-member room fans out to a thousand. A celebrity
broadcast fans out to millions, and that is the case that breaks naive designs: a single incoming
message triggers millions of outbound pushes, so the write is cheap and the fan-out is the entire
load. Sizing a chat system is sizing the fan-out, not the ingest.

```console runnable
$ docker rm -f bus sub1 sub2 sub3 sub4 sub5 sub6
bus
sub1
sub2
sub3
sub4
sub5
sub6
$ docker network rm chat
chat
```

## Assert on the capture, not on the live stream

Delivery over a bus is transient: a subscriber that was a millisecond late missed the message, and a
check that read the live stream would race the subscription setup and pass or fail at random. So the
practice task uses the course's evidence contract -- it captures the fan-out count and the number of
inboxes that actually received the message as JSON lines with `cap`, then asserts the invariant that
defines fan-out (one publish reached every connected subscriber) over the captured records with
`assert-evidence`. The count the broker returned and the counts the inboxes show are stable facts;
the instant of delivery was not.

```quiz
id: wfo-push
question: "Why does a chat system need WebSockets, SSE or long-polling at all, rather than the ordinary request/response every other service in this course used?"
options:
  - text: "Chat is a push problem: a client must receive a message it never requested, but a server cannot open a connection to a client behind a NAT, so the client holds a long-lived channel open and the server pushes down it"
    correct: true
  - text: "Ordinary HTTP cannot carry text messages, only files, so a streaming protocol is required"
    correct: false
  - text: "WebSockets are faster than HTTP for every workload, so chat uses them for throughput"
    correct: false
  - text: "A chat message is too large for a single HTTP response and must be streamed in frames"
    correct: false
explain: "The defining constraint is direction. Alice's phone did not ask for Bob's message, yet it must arrive unprompted and promptly, and the server cannot dial the phone because the phone sits behind NATs and firewalls that only allow outbound connections. So the client opens a long-lived channel outbound -- a held-open poll, an SSE stream, or a WebSocket -- and the server pushes messages down it. The transports differ in cost and directionality, but they all exist to solve server-initiated delivery over a network built for client-initiated requests."
```

```quiz
id: wfo-sse-vs-ws
question: "A team wants the simplest transport for a notifications feed that is almost entirely server-to-client. Why might SSE fit better than WebSockets here, and what is the catch for a chat system?"
options:
  - text: "SSE is one never-ending HTTP response with built-in auto-reconnect, ideal for a one-directional feed; the catch is it is server-to-client only, so a chat client would still need a separate channel for its own sends"
    correct: true
  - text: "SSE is bidirectional like WebSockets but uses less bandwidth, so it is strictly better for chat too"
    correct: false
  - text: "SSE keeps messages durably so no bus is needed, while WebSockets lose messages on disconnect"
    correct: false
  - text: "SSE works only inside a single data center, so it is simpler but cannot reach real clients"
    correct: false
explain: "SSE is a single HTTP response the server never closes, writing data: lines as events arrive, and the browser's EventSource reconnects on its own -- which makes a server-to-client feed trivial to build and operate. The limitation is that it carries data in one direction only. A notifications feed is fine with that. Chat needs the client to send too, so with SSE the uplink becomes separate POSTs while the downlink is the stream; WebSockets carry both directions over one connection, which is why chat usually prefers them despite the heavier operational cost of stateful sockets pinned to a gateway."
```

```quiz
id: wfo-bus
question: "A room has 1,000 online members whose connections are spread across 20 gateways. Bob's message arrives at one gateway. Why is a pub/sub bus the standard way to reach the other 950 connections?"
options:
  - text: "Bob's gateway publishes the message to the room's channel once; every gateway subscribed to that channel receives a copy and pushes to the connections it locally holds, so one publish reaches all gateways without any gateway tracking the others"
    correct: true
  - text: "The bus stores every connection's address so Bob's gateway can open a direct socket to each of the other 950 clients"
    correct: false
  - text: "The load balancer re-routes all 1,000 connections onto Bob's gateway when he sends, so one gateway handles the fan-out"
    correct: false
  - text: "The bus is only an optimization; without it each gateway polls the database for new messages, which is equally fast"
    correct: false
explain: "No single gateway holds a large room's connections, so delivery is inherently a cross-gateway problem. A bus inverts it: the sending gateway publishes once to a per-room channel, and every gateway that has subscribed because it holds a connection in that room gets a copy and fans out locally. Gateways never need to discover or address each other, and adding gateways does not change the publish. That decoupling -- publish once, the broker handles who is listening -- is exactly what pub/sub gives you, and it is why Redis pub/sub (or Kafka, or a dedicated bus) sits behind the gateways in essentially every real chat design."
```

```mistakes
- mistake: "Treating chat as request/response and polling the server on a timer for new messages"
  fix: "A fixed poll adds latency up to the poll interval and wastes a request every interval when nothing happened. Chat is push: hold a long-lived channel open (WebSocket for two-way, SSE for a server-to-client feed, long-polling only as a fallback) so the server delivers the instant a message exists, with no request in flight."
- mistake: "Sizing a chat system by its message ingest rate"
  fix: "The write is cheap; the fan-out is the load. One message to a million-member broadcast is one ingest and a million deliveries. Size the outbound push rate -- messages times the fan-out ratio -- and design the celebrity/large-room case explicitly, because that is where the fan-out, not the ingest, overwhelms a naive design."
- mistake: "Assuming a gateway can reach every connection in a room because it received the message"
  fix: "A gateway holds only the connections the load balancer pinned to it, a fraction of a large room. Reaching the rest means publishing to a bus every gateway subscribes to, so one publish fans out across all gateways. A gateway that tries to track and dial the others reinvents the bus, badly."
- mistake: "Publishing to a pub/sub channel and assuming late or disconnected subscribers still get the message"
  fix: "Plain pub/sub delivers only to subscribers connected at publish time and keeps no backlog, so a client that was reconnecting missed it. For messages that must survive a gap you need durable storage or a log with offsets behind the live bus; the live fan-out is for immediacy, not durability, and the two are separate mechanisms."
```

## Practice

```task
id: xwfo-measure-fanout
title: "Fan one message out and prove every connection got it"
goal: |
  The setup has built a network `chat` with a Redis fan-out bus `bus` and five subscriber containers
  `sub1`..`sub5`, each already subscribed to the channel `room` and writing arrivals to its own
  `/tmp/inbox.log`. It has truncated `/tmp/evidence.jsonl`.

  Send one message and measure the fan-out end to end.

  1. Publish a message to `room`. The PUBLISH command returns the number of subscribers it reached --
     that is the fan-out. Capture event `fanout` with field `n=<that number>`.
  2. Read each subscriber's inbox and count how many of the five actually contain your message.
     Capture event `delivered` with field `n=<that count>`.

  The delivery is transient, so capture the counts and let the checks assert the invariant that one
  publish reached every connected subscriber.
hints:
  - "`docker exec bus redis-cli publish room 'some message'` prints the number of subscribers that received it; grab it into a variable."
  - "Use a distinctive message so grepping an inbox for it is unambiguous, e.g. `msg=fanout-check-42`."
  - "`docker exec sub$i grep -q \"$msg\" /tmp/inbox.log` succeeds when that inbox received the message; tally it across sub1..sub5."
  - "`cap fanout n=\"$f\"` and `cap delivered n=\"$got\"` write the evidence lines the checks read back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f bus sub1 sub2 sub3 sub4 sub5 >/dev/null 2>&1 || true
  docker network rm chat >/dev/null 2>&1 || true
  docker network create chat >/dev/null
  docker run -d --name bus --network chat redis:7-alpine redis-server --protected-mode no >/dev/null
  wait-for --timeout 30 -- docker exec bus redis-cli ping
  for i in 1 2 3 4 5; do
    docker run -d --name sub$i --network chat redis:7-alpine tail -f /dev/null >/dev/null
    docker exec -d sub$i sh -c 'redis-cli -h bus subscribe room > /tmp/inbox.log 2>&1'
  done
  wait-for --timeout 20 -- sh -c '[ "$(docker exec bus redis-cli publish room _ready)" -ge 5 ]'
checks:
  - name: "the broker reported a fan-out of five"
    run: assert-evidence fanout --where n=5 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "all five inboxes actually received the message"
    run: assert-evidence delivered --where n=5 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the bus still fans out to every subscriber now"
    run: docker exec bus redis-cli publish room still-here
    expect: "5"
    within: 20
solution: |
  msg=fanout-check-42
  f=$(docker exec bus redis-cli publish room "$msg")
  cap fanout n="$f"
  got=0
  for i in 1 2 3 4 5; do
    docker exec sub$i grep -q "$msg" /tmp/inbox.log && got=$((got+1))
  done
  cap delivered n="$got"
```

The fan-out is the system. You separated the edge -- the long-lived channel a client holds, WebSocket
or SSE -- from the bus that carries one message to connections on every gateway, built that bus on
pub/sub, and measured the one number that matters: a single publish turning into a delivery on every
connection that should see it. The next lesson adds the other half of a chat system's live state --
not what was said, but who is here to hear it -- and watches that presence converge as clients come
and go.
