---
id: java-clients
title: Java with Jedis and Lettuce
summary: "Read Redis code in Java with the two official clients: Jedis, synchronous and pooled, and Lettuce, built on Netty with synchronous, asynchronous and reactive APIs over a shared connection. See how each does commands, pipelines, transactions and the stack modules, and when to pick which."
minutes: 25
objectives:
  - 'Read Jedis code: `JedisPooled`, commands, pipelines and transactions'
  - 'Read Lettuce code: `RedisClient`, a connection, and its sync, async and reactive APIs'
  - Explain why Jedis pools connections while Lettuce shares one
  - Choose between the two for an application
sources:
  - title: "Jedis guide"
    url: https://redis.io/docs/latest/develop/clients/jedis/
  - title: "Connect with Jedis"
    url: https://redis.io/docs/latest/develop/clients/jedis/connect/
  - title: "Pipelines and transactions in Jedis"
    url: https://redis.io/docs/latest/develop/clients/jedis/transpipe/
  - title: "Lettuce guide"
    url: https://redis.io/docs/latest/develop/clients/lettuce/
  - title: "Connect with Lettuce"
    url: https://redis.io/docs/latest/develop/clients/lettuce/connect/
  - title: "Pipelines and transactions in Lettuce"
    url: https://redis.io/docs/latest/develop/clients/lettuce/transpipe/
resources:
  - title: "Jedis in production"
    url: https://redis.io/docs/latest/develop/clients/jedis/produsage/
    kind: guide
    note: "Pool sizing, timeouts and retries for Jedis."
  - title: "Lettuce in production"
    url: https://redis.io/docs/latest/develop/clients/lettuce/produsage/
    kind: guide
    note: "Timeouts, topology refresh and reconnection for Lettuce."
  - title: "Vector search with Jedis"
    url: https://redis.io/docs/latest/develop/clients/jedis/vecsearch/
    kind: docs
    note: "KNN queries with byte-array parameters, as in the node-redis lesson."
---

## Two official clients

Java has two official Redis clients with different designs. **Jedis** is small and synchronous: each call blocks its thread until the reply arrives, and threads share a **pool** of connections. **Lettuce** is built on Netty: one thread-safe connection is shared by the whole application and commands are multiplexed on it, like [[node-redis]], with synchronous, asynchronous and reactive views of the same connection.

## Jedis

`JedisPooled` is a client with a built-in connection pool; method names are the command names in camel case:

```java
import redis.clients.jedis.JedisPooled;
import redis.clients.jedis.params.SetParams;
import java.util.Map;

JedisPooled jedis = new JedisPooled("localhost", 6379);

jedis.set("app:greeting", "hello", SetParams.setParams().ex(60).nx()); // SET ... EX 60 NX
String v = jedis.get("app:greeting");                                  // "hello"
jedis.hset("user:7", Map.of("name", "Ines", "country", "PT"));
Map<String, String> user = jedis.hgetAll("user:7");
jedis.close();
```

Options are built with parameter objects such as `SetParams`. Each call borrows a connection from the pool and returns it, so `JedisPooled` is safe to share between threads.

A pipeline queues commands and hands back `Response` placeholders that fill in when it is synced; a transaction is the same with `MULTI`/`EXEC`:

```java
import redis.clients.jedis.Pipeline;
import redis.clients.jedis.Response;
import redis.clients.jedis.AbstractTransaction;

try (Pipeline p = jedis.pipelined()) {
    Response<Long> hits = p.incr("app:hits");
    p.expire("app:hits", 60);
    p.sync();                         // one round trip
    System.out.println(hits.get());   // 1
}

try (AbstractTransaction tx = jedis.multi()) {
    tx.decrBy("stock:pen", 3);
    tx.rpush("orders", "pen:3");
    System.out.println(tx.exec());    // [7, 1]
}
```

Jedis includes the stack modules: `jedis.jsonSet`, `jedis.ftCreate` and `jedis.ftSearch`, `jedis.tsAdd`, `jedis.bfAdd` and the rest, with query builders such as `Query` and `FTCreateParams`.

## Lettuce

Lettuce separates the client, which knows how to connect, from connections, which carry commands:

```java
import io.lettuce.core.RedisClient;
import io.lettuce.core.SetArgs;
import io.lettuce.core.api.StatefulRedisConnection;
import io.lettuce.core.api.sync.RedisCommands;
import io.lettuce.core.api.async.RedisAsyncCommands;

RedisClient client = RedisClient.create("redis://localhost:6379");
StatefulRedisConnection<String, String> conn = client.connect();

RedisCommands<String, String> sync = conn.sync();
sync.set("app:greeting", "hello", SetArgs.Builder.ex(60).nx());
System.out.println(sync.get("app:greeting"));            // hello

RedisAsyncCommands<String, String> async = conn.async();
async.incr("app:hits").thenAccept(n -> System.out.println(n));  // a CompletableFuture-like RedisFuture

conn.close();
client.shutdown();
```

`conn.sync()`, `conn.async()` and `conn.reactive()` are three APIs over the same connection: blocking calls, `RedisFuture`s, and Project Reactor `Mono` and `Flux` values. Many threads share `conn`; there is no pool to size, except for the cases node-redis also needed a second connection: blocking commands, `WATCH` transactions and subscriptions.

Lettuce pipelines through its async API: commands sent without waiting are written back to back, and `setAutoFlushCommands(false)` with `flushCommands()` batches them into one write. Transactions use `multi()` and `exec()` on a connection:

```java
sync.multi();
sync.decrby("stock:pen", 3);
sync.rpush("orders", "pen:3");
TransactionResult result = sync.exec();   // holds 7 and 1, in order
```

## Which one

| | Jedis | Lettuce |
|---|---|---|
| Model | Blocking calls, connection pool | Shared connection, multiplexed |
| APIs | Synchronous | Sync, async, reactive |
| Fits | Simple services, thread-per-request code | High concurrency, reactive stacks such as Spring WebFlux |
| Stack modules | Built in | JSON, search and others built in recent versions |

Spring Data Redis uses Lettuce by default and supports Jedis. Both support RESP3, TLS, Sentinel, cluster and client-side caching.

```mistakes
- **Sharing one plain Jedis connection between threads.** A `Jedis` object is not thread-safe; use `JedisPooled` or a pool.
- **Running BLPOP on Lettuce's shared connection.** It blocks every command multiplexed on it; open a dedicated connection.
- **Forgetting client.shutdown() in Lettuce.** Netty threads keep the JVM alive.
```

## Practice

```quiz
id: jv-model
question: How do many threads share Redis in Jedis and in Lettuce?
options:
  - Both multiplex one connection
  - Both use a pool
  - text: Jedis borrows from a connection pool; Lettuce multiplexes one shared connection
    correct: true
  - Jedis multiplexes; Lettuce pools
explain: Lettuce's design is the same as node-redis's.
```

```quiz
id: jv-response
question: In a Jedis pipeline, when does a Response<Long> hold its value?
options:
  - Immediately
  - text: After p.sync() reads the replies
    correct: true
  - After the next command
  - Never; use exec()
explain: It is a placeholder until then.
```

```quiz
id: jv-lettuce-apis
question: Which three APIs does a Lettuce connection offer?
options:
  - text: sync, async and reactive
    correct: true
  - pooled, shared and blocking
  - get, set and del
  - RESP2, RESP3 and inline
explain: All three run over the same connection.
```

```quiz
id: jv-reactive
question: A Spring WebFlux service needs a non-blocking Redis client. Which fits?
options:
  - Jedis
  - text: Lettuce, through its reactive API
    correct: true
  - Neither
  - redis-cli
explain: Jedis calls block the thread.
```

```task
id: jv-translate
title: Replay a Jedis call
goal: |
  A Java service runs this. Send the same command with `redis-cli`:

  ~~~java
  jedis.set("lab:jv:lock", "worker-3", SetParams.setParams().nx().px(30000));
  ~~~
setup: |
  redis-cli DEL lab:jv:lock >/dev/null
hints:
  - "`nx()` is `NX` and `px(30000)` is `PX 30000`."
checks:
  - name: the lock holds worker-3
    run: redis-cli GET lab:jv:lock
    expect: worker-3
  - name: it expires within 30 seconds
    run: t=$(redis-cli PTTL lab:jv:lock); [ "$t" -gt 0 ] && [ "$t" -le 30000 ] && echo ok
    expect: ok
solution: |
  redis-cli SET lab:jv:lock worker-3 NX PX 30000
```
