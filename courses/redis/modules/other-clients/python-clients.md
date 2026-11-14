---
id: python-clients
title: Python with redis-py and RedisVL
summary: "Read Redis code written in Python: connect with redis-py, run commands that mirror the ones you know, pipeline and transact, use asyncio, the stack modules and client-side caching, and see how RedisVL wraps vector search for AI applications. Map each piece onto what you built with node-redis."
minutes: 25
objectives:
  - Read a redis-py program and map its calls onto Redis commands and node-redis
  - Know how redis-py decodes replies, pools connections and selects RESP3
  - Recognise pipelines, transactions, `WATCH`, `scan_iter` and the asyncio client
  - Know what RedisVL adds on top of redis-py for vector search
sources:
  - title: "redis-py guide"
    url: https://redis.io/docs/latest/develop/clients/redis-py/
  - title: "Connect with redis-py"
    url: https://redis.io/docs/latest/develop/clients/redis-py/connect/
  - title: "Pipelines and transactions in redis-py"
    url: https://redis.io/docs/latest/develop/clients/redis-py/transpipe/
  - title: "Asyncio in redis-py"
    url: https://redis.io/docs/latest/develop/clients/redis-py/async/
  - title: "Scan iteration in redis-py"
    url: https://redis.io/docs/latest/develop/clients/redis-py/scaniter/
  - title: "Index and query JSON with redis-py"
    url: https://redis.io/docs/latest/develop/clients/redis-py/queryjson/
  - title: "Vector search with redis-py"
    url: https://redis.io/docs/latest/develop/clients/redis-py/vecsearch/
  - title: "RedisVL"
    url: https://redis.io/docs/latest/develop/clients/redis-vl/
resources:
  - title: "redis-py error handling"
    url: https://redis.io/docs/latest/develop/clients/redis-py/error-handling/
    kind: docs
    note: "The exception classes and which ones to retry."
  - title: "redis-py in production"
    url: https://redis.io/docs/latest/develop/clients/redis-py/produsage/
    kind: guide
    note: "Timeouts, health checks, retries and pool sizing."
  - title: "redis-py with Azure Managed Redis"
    url: https://redis.io/docs/latest/develop/clients/redis-py/amr/
    kind: docs
    note: "Authenticating with Microsoft Entra ID instead of a password."
---

## Why read other clients

The commands are the same in every language; only the wrapping changes. A team rarely uses one language, and examples in the docs, issues and answers online come in Python, Java, Go and C# as often as TypeScript. This module reads each official client's way of doing what [[node-redis]] did, so any of them is familiar. The sandbox has no runtime for these languages, so the code here is read, not run.

## Connecting and commands

redis-py is the official Python client. A `Redis` object is the client; method names are the command names in lower case:

```python
import redis

r = redis.Redis(host="localhost", port=6379, decode_responses=True, protocol=3)

r.set("app:greeting", "hello", ex=60, nx=True)      # SET app:greeting hello EX 60 NX
print(r.get("app:greeting"))                         # 'hello'
r.hset("user:7", mapping={"name": "Ines", "country": "PT"})
print(r.hgetall("user:7"))                           # {'name': 'Ines', 'country': 'PT'}
print(r.zadd("app:scores", {"ana": 10, "bo": 7}))    # 2
```

Three things differ from node-redis:

- **Replies are bytes by default.** Without `decode_responses=True`, `r.get` returns `b'hello'`. Keep it off for binary values such as packed vectors.
- **Options are keyword arguments**: `ex=60, nx=True` where node-redis took an options object.
- **Connections come from a pool.** Each `Redis` object owns a `ConnectionPool`; a command borrows a connection, so many threads can share one client. node-redis multiplexed one connection instead.

`redis.from_url("redis://user:pass@host:6379/0")` takes the same URLs as the [[node-redis]] lessons. `protocol=3` selects RESP3.

## Pipelines and transactions

```python
pipe = r.pipeline(transaction=False)     # just a pipeline
pipe.incr("app:hits").expire("app:hits", 60)
print(pipe.execute())                    # [1, True]

with r.pipeline() as pipe:               # transaction=True is the default: MULTI ... EXEC
    while True:
        try:
            pipe.watch("acct:ana")
            balance = int(pipe.get("acct:ana"))
            pipe.multi()
            pipe.set("acct:ana", balance - 30)
            pipe.execute()
            break
        except redis.WatchError:
            continue
```

`pipeline()` wraps commands in `MULTI`/`EXEC` unless told not to, the opposite default of node-redis, where `multi()` is the transaction and `execAsPipeline` the plain batch. After `watch`, commands run immediately until `multi()` starts queueing, the pattern from [[transactions]].

## Scanning, async and the stack

`r.scan_iter(match="user:*", count=500)` wraps `SCAN` ([[keys-and-the-keyspace]]) in a Python iterator that follows the cursor; `hscan_iter`, `sscan_iter` and `zscan_iter` do the same for collections.

`redis.asyncio` is the same API with `await`:

```python
import redis.asyncio as redis

async def main():
    r = redis.Redis(decode_responses=True)
    await r.set("k", "v")
    print(await r.get("k"))
    await r.aclose()
```

The modules hang off the client like node-redis's `client.json` and `client.ft`:

```python
from redis.commands.search.field import TagField, NumericField
from redis.commands.search.index_definition import IndexDefinition, IndexType
from redis.commands.search.query import Query

r.json().set("app:user:1", "$", {"name": "Ada", "visits": 0})
r.ft("app:products").create_index(
    [TagField("category"), NumericField("price", sortable=True)],
    definition=IndexDefinition(prefix=["product:"], index_type=IndexType.HASH),
)
res = r.ft("app:products").search(Query("@category:{office}").sort_by("price").paging(0, 3))
print(res.total, [doc.id for doc in res.docs])
```

`r.ts()`, `r.bf()`, `r.cf()`, `r.cms()`, `r.topk()` and `r.tdigest()` cover the other types. Client-side caching ([[client-side-caching]]) is turned on with `protocol=3` and a `cache_config=CacheConfig()` argument.

## RedisVL

**RedisVL** is a Python library built on redis-py for AI applications. It describes an index as a schema (a dictionary or YAML file), loads documents, and runs vector queries without writing `FT.SEARCH` syntax by hand:

```python
from redisvl.index import SearchIndex
from redisvl.query import VectorQuery

index = SearchIndex.from_dict({
    "index": {"name": "docs", "prefix": "doc"},
    "fields": [
        {"name": "title", "type": "text"},
        {"name": "embedding", "type": "vector",
         "attrs": {"dims": 384, "algorithm": "hnsw", "distance_metric": "cosine", "datatype": "float32"}},
    ],
}, redis_url="redis://localhost:6379")
index.create(overwrite=True)

results = index.query(VectorQuery(vector=query_vector, vector_field_name="embedding",
                                  return_fields=["title"], num_results=3))
```

It also ships the building blocks the [[vector-search]] module described: vectorizers that call embedding models, a semantic cache for LLM answers, semantic routing and session memory. Its command-line tool `rvl` creates and inspects indexes.

```mistakes
- **Forgetting decode_responses.** Replies come back as bytes, and string comparisons silently fail.
- **Assuming pipeline() is not a transaction.** In redis-py it is, unless transaction=False.
- **Using the synchronous client inside asyncio code.** It blocks the event loop; use redis.asyncio.
```

## Practice

```quiz
id: py-bytes
question: What does r.get('k') return in redis-py when decode_responses is not set?
options:
  - A str
  - text: Bytes, such as b'v'
    correct: true
  - None always
  - A Response object
explain: decode_responses=True turns replies into str.
```

```quiz
id: py-pipeline
question: What does r.pipeline() send by default in redis-py?
options:
  - Commands without MULTI
  - text: The commands wrapped in MULTI and EXEC
    correct: true
  - A Lua script
  - One command at a time
explain: Pass transaction=False for a plain pipeline.
```

```quiz
id: py-pool
question: How does redis-py let many threads share one Redis object?
options:
  - It multiplexes one connection
  - text: Each command borrows a connection from the client's ConnectionPool
    correct: true
  - It opens a connection per call and closes it
  - It cannot
explain: node-redis multiplexes instead.
```

```quiz
id: py-redisvl
question: What is RedisVL?
options:
  - A Redis server module
  - text: A Python library on redis-py for vector search and AI patterns such as semantic caching
    correct: true
  - The vector set data type
  - A command-line replacement for redis-cli
explain: It wraps FT.CREATE and FT.SEARCH behind schemas and query objects.
```

```quiz
id: py-scan
question: Which redis-py call walks all keys matching user:* without blocking the server?
options:
  - r.keys('user:*')
  - text: r.scan_iter(match='user:*')
    correct: true
  - r.ft().search('user:*')
  - r.get('user:*')
explain: It follows SCAN's cursor for you.
```

```task
id: py-translate
title: Replay a redis-py pipeline
goal: |
  A Python service runs this. Send the same commands with `redis-cli`, in one transaction as redis-py would:

  ~~~python
  pipe = r.pipeline()
  pipe.incr("lab:py:hits")
  pipe.expire("lab:py:hits", 60)
  pipe.rpush("lab:py:log", "hit")
  pipe.execute()
  ~~~
setup: |
  redis-cli DEL lab:py:hits lab:py:log >/dev/null
hints:
  - "`r.pipeline()` is a transaction by default: `MULTI`, the three commands, `EXEC`."
  - "`printf 'MULTI\\nINCR lab:py:hits\\nEXPIRE lab:py:hits 60\\nRPUSH lab:py:log hit\\nEXEC\\n' | redis-cli`"
checks:
  - name: the counter is 1 and expires
    run: t=$(redis-cli TTL lab:py:hits); [ "$(redis-cli GET lab:py:hits)" = 1 ] && [ "$t" -gt 0 ] && [ "$t" -le 60 ] && echo ok
    expect: ok
  - name: the log has one entry
    run: redis-cli LRANGE lab:py:log 0 -1
    expect: hit
solution: |
  printf 'MULTI\nINCR lab:py:hits\nEXPIRE lab:py:hits 60\nRPUSH lab:py:log hit\nEXEC\n' | redis-cli
```
