---
id: more-clients
title: C, PHP, Ruby, Rust, and object mapping
summary: "Read Redis code in the remaining official clients: hiredis in C, Predis in PHP, redis-rb in Ruby and redis-rs in Rust. Meet the Redis OM libraries that map objects onto JSON and search, smart client handoffs during server maintenance, and how the docs track which client versions support which features."
minutes: 25
objectives:
  - 'Read hiredis code: format strings, reply objects, and pipelining with redisAppendCommand'
  - Recognise Predis, redis-rb and redis-rs calls, pipelines and transactions
  - Explain what the Redis OM libraries do
  - Explain smart client handoffs, and where to check a client's feature support
sources:
  - title: "hiredis guide"
    url: https://redis.io/docs/latest/develop/clients/hiredis/
  - title: "Issue commands with hiredis"
    url: https://redis.io/docs/latest/develop/clients/hiredis/issue-commands/
  - title: "Handle replies with hiredis"
    url: https://redis.io/docs/latest/develop/clients/hiredis/handle-replies/
  - title: "Predis guide"
    url: https://redis.io/docs/latest/develop/clients/php/
  - title: "redis-rb guide"
    url: https://redis.io/docs/latest/develop/clients/ruby/
  - title: "redis-rs guide"
    url: https://redis.io/docs/latest/develop/clients/rust/
  - title: "Object mapping libraries"
    url: https://redis.io/docs/latest/develop/clients/om-clients/
  - title: "Smart client handoffs"
    url: https://redis.io/docs/latest/develop/clients/sch/
  - title: "Client feature support"
    url: https://redis.io/docs/latest/develop/clients/version-support/
resources:
  - title: "hiredis with libevent"
    url: https://redis.io/docs/latest/develop/clients/hiredis/int-examples/libevent-integration/
    kind: docs
    note: "The asynchronous API driven by an event loop."
  - title: "redis-rs with Azure Managed Redis"
    url: https://redis.io/docs/latest/develop/clients/rust/amr/
    kind: docs
    note: "Token authentication with Microsoft Entra ID."
---

## hiredis (C)

hiredis is the minimal C client that `redis-cli` itself uses, and the base of many other clients. `redisCommand` takes a printf-style format, where `%s` inserts a C string and `%b` a binary buffer with its length, and returns a `redisReply` whose `type` says what came back:

```c
#include <hiredis/hiredis.h>

redisContext *c = redisConnect("127.0.0.1", 6379);
if (c == NULL || c->err) { /* handle the connection error */ }

redisReply *reply = redisCommand(c, "SET %s %s", "app:greeting", "hello");
freeReplyObject(reply);

reply = redisCommand(c, "GET %s", "app:greeting");
if (reply->type == REDIS_REPLY_STRING) printf("%s\n", reply->str);   // hello
freeReplyObject(reply);

redisAppendCommand(c, "INCR %s", "app:hits");     // queued, not sent yet
redisAppendCommand(c, "EXPIRE %s 60", "app:hits");
redisGetReply(c, (void **)&reply); freeReplyObject(reply);   // sends both, reads the first reply
redisGetReply(c, (void **)&reply); freeReplyObject(reply);

redisFree(c);
```

The reply types follow RESP ([[resp-protocol]]): `REDIS_REPLY_STRING`, `INTEGER`, `ARRAY` (with `element` and `elements`), `NIL`, `ERROR`, and RESP3's `MAP`, `SET`, `DOUBLE` and `PUSH`. Every reply must be freed. `redisAppendCommand` followed by `redisGetReply` is a pipeline. The asynchronous API, `redisAsyncContext`, plugs into event loops such as libevent, libuv and Qt.

## Predis (PHP)

```php
$r = new Predis\Client(['host' => '127.0.0.1', 'port' => 6379]);
$r->set('app:greeting', 'hello', 'EX', 60, 'NX');
echo $r->get('app:greeting');

$replies = $r->pipeline(function ($pipe) {
    $pipe->incr('app:hits');
    $pipe->expire('app:hits', 60);
});
$replies = $r->transaction(function ($tx) {
    $tx->decrby('stock:pen', 3);
    $tx->rpush('orders', 'pen:3');
});
```

Predis is a pure-PHP library and the client the docs cover; PhpRedis is a C extension with a similar API.

## redis-rb (Ruby)

```ruby
redis = Redis.new(url: "redis://localhost:6379")
redis.set("app:greeting", "hello", ex: 60, nx: true)
redis.get("app:greeting")                      # => "hello"

redis.pipelined do |pipe|
  pipe.incr("app:hits")
  pipe.expire("app:hits", 60)
end                                            # => [1, true]

redis.multi do |tx|
  tx.decrby("stock:pen", 3)
  tx.rpush("orders", "pen:3")
end                                            # => [7, 1]
```

## redis-rs (Rust)

```rust
use redis::Commands;

let client = redis::Client::open("redis://127.0.0.1/")?;
let mut con = client.get_connection()?;

let _: () = con.set_ex("app:greeting", "hello", 60)?;
let greeting: String = con.get("app:greeting")?;
let missing: Option<String> = con.get("app:missing")?;     // None for a missing key

let (hits,): (i64,) = redis::pipe()
    .atomic()                                   // MULTI ... EXEC; leave it out for a plain pipeline
    .incr("app:hits", 1)
    .expire("app:hits", 60).ignore()
    .query(&mut con)?;
```

The reply is converted to whatever type the variable declares, and a type that cannot hold the reply is an error. `Option<T>` is how Rust code receives a nil. The async API runs on Tokio, and `MultiplexedConnection` multiplexes like [[node-redis]].

## Object mapping

The **Redis OM** libraries (for Python, .NET, Node.js and Java with Spring) map classes onto JSON documents or hashes and create the search index from annotations on the class. They then turn method calls such as `find().where('age').gte(18)` into `FT.SEARCH` queries ([[search-queries]]). They suit applications that want an ORM-like layer; the cost is less control over key names and index options than the commands give.

## Smart client handoffs

Managed Redis services move databases between nodes for upgrades and rebalancing. With **smart client handoffs**, a client connected over RESP3 receives push notifications before and during such maintenance: the server warns that a slot or endpoint is moving, the client relaxes its timeouts while the move happens, and it opens a connection to the new endpoint before the old one closes. Requests do not fail during the move. The feature is available on Redis Cloud and Redis Software, and recent versions of redis-py, node-redis, Jedis, go-redis and Lettuce support it.

## Which version supports what

Clients add features at their own pace: RESP3, client-side caching, new commands such as vector sets or hash field expiry, and smart client handoffs. The docs' **client feature support** page tables which version of each official client first supports each feature. Check it before relying on a feature in a language you have not used.

```mistakes
- **Not freeing hiredis replies.** Every redisReply must go to freeReplyObject, or the program leaks.
- **Building hiredis commands by string concatenation.** Use %s or %b; a value containing a space then stays one argument.
- **Expecting a client to support a new command on day one.** Check the client feature support page, or send it raw.
```

## Practice

```quiz
id: mc-hiredis-b
question: In hiredis, how do you pass a binary value with an embedded NUL byte?
options:
  - "%s"
  - text: "%b, with a pointer and a length"
    correct: true
  - "%d"
  - It is impossible
explain: "%s stops at the first NUL."
```

```quiz
id: mc-hiredis-pipe
question: How does hiredis pipeline commands?
options:
  - With MULTI
  - text: redisAppendCommand queues them; redisGetReply sends and reads replies one by one
    correct: true
  - With a pipeline object
  - It cannot
explain: The output buffer is flushed on the first redisGetReply.
```

```quiz
id: mc-rust-nil
question: How does redis-rs return a missing key?
options:
  - An empty string
  - text: None, when the result type is Option<T>
    correct: true
  - An exception
  - The value 0
explain: The declared type decides the conversion.
```

```quiz
id: mc-om
question: What do the Redis OM libraries do?
options:
  - Replace the server's query engine
  - text: Map classes onto JSON or hashes and turn method calls into search queries
    correct: true
  - Provide client-side caching
  - Manage clusters
explain: An ORM-like layer over the commands.
```

```quiz
id: mc-sch
question: What do smart client handoffs give a client during managed maintenance?
options:
  - Automatic failover to a replica
  - text: Notifications that let it relax timeouts and move to the new endpoint before the old one closes
    correct: true
  - A local cache
  - Faster commands
explain: They need RESP3, since the notifications are pushes.
```

```task
id: mc-translate
title: Replay a hiredis pipeline
goal: |
  A C program runs this. Send the same commands with `redis-cli`:

  ~~~c
  redisAppendCommand(c, "HSET %s %s %s", "lab:mc:job", "state", "queued");
  redisAppendCommand(c, "LPUSH %s %s", "lab:mc:queue", "lab:mc:job");
  ~~~
setup: |
  redis-cli DEL lab:mc:job lab:mc:queue >/dev/null
hints:
  - "Each format string is one command, with %s replaced by the next argument."
checks:
  - name: the job is queued
    run: redis-cli HGET lab:mc:job state; redis-cli LRANGE lab:mc:queue 0 -1
    expect: |
      queued
      lab:mc:job
solution: |
  redis-cli HSET lab:mc:job state queued
  redis-cli LPUSH lab:mc:queue lab:mc:job
```
