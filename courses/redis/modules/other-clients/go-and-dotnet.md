---
id: go-and-dotnet
title: Go with go-redis, and C# with NRedisStack
summary: "Read Redis code in Go and C#. go-redis returns a command object per call with an explicit context and error, pools connections, and pipelines with Pipelined and TxPipelined. StackExchange.Redis multiplexes like node-redis, and NRedisStack adds the stack modules; its transactions use conditions instead of WATCH."
minutes: 25
objectives:
  - 'Read go-redis code: options, contexts, `Result()` and `redis.Nil`'
  - Recognise go-redis pipelines, transactions with `Watch`, and its connection pool
  - 'Read StackExchange.Redis code: `ConnectionMultiplexer`, `IDatabase` and async calls'
  - Explain conditional transactions in .NET and what NRedisStack adds
sources:
  - title: "go-redis guide"
    url: https://redis.io/docs/latest/develop/clients/go/
  - title: "Connect with go-redis"
    url: https://redis.io/docs/latest/develop/clients/go/connect/
  - title: "Pipelines and transactions in go-redis"
    url: https://redis.io/docs/latest/develop/clients/go/transpipe/
  - title: "NRedisStack guide"
    url: https://redis.io/docs/latest/develop/clients/dotnet/
  - title: "Connect with NRedisStack"
    url: https://redis.io/docs/latest/develop/clients/dotnet/connect/
  - title: "Conditional execution in .NET"
    url: https://redis.io/docs/latest/develop/clients/dotnet/condexec/
  - title: "Pipelines and transactions in .NET"
    url: https://redis.io/docs/latest/develop/clients/dotnet/transpipe/
resources:
  - title: "go-redis automatic pipelining"
    url: https://redis.io/docs/latest/develop/clients/go/autopipeline/
    kind: docs
    note: "Batching concurrent commands from many goroutines into pipelines."
  - title: "Using NRedisStack's module APIs"
    url: https://redis.io/docs/latest/develop/clients/dotnet/nredisstack/
    kind: docs
    note: "JSON, search, time series and probabilistic commands from C#."
  - title: "go-redis in production"
    url: https://redis.io/docs/latest/develop/clients/go/produsage/
    kind: guide
    note: "Timeouts, pool sizes and retries."
---

## go-redis

go-redis is the official Go client. A `redis.Client` holds a pool of connections and is safe to use from many goroutines. Every call takes a `context.Context` for timeouts and cancellation, and returns a command object whose `Result()` gives the value and an error:

```go
import (
    "context"
    "errors"
    "fmt"
    "time"

    "github.com/redis/go-redis/v9"
)

ctx := context.Background()
rdb := redis.NewClient(&redis.Options{Addr: "localhost:6379", Protocol: 3, PoolSize: 20})

err := rdb.SetNX(ctx, "app:greeting", "hello", 60*time.Second).Err()   // SET ... NX EX 60

val, err := rdb.Get(ctx, "app:missing").Result()
if errors.Is(err, redis.Nil) {
    fmt.Println("no such key")          // a missing key is the error redis.Nil, not ""
} else if err != nil {
    panic(err)
} else {
    fmt.Println(val)
}

rdb.HSet(ctx, "user:7", "name", "Ines", "country", "PT")
user, _ := rdb.HGetAll(ctx, "user:7").Result()   // map[string]string
```

Go has no null string, so a missing key comes back as the error `redis.Nil`. Code that treats every error as a failure must test for it first.

Pipelines and transactions take a function that queues commands:

```go
cmds, err := rdb.Pipelined(ctx, func(pipe redis.Pipeliner) error {
    pipe.Incr(ctx, "app:hits")
    pipe.Expire(ctx, "app:hits", time.Minute)
    return nil
})                                   // one round trip; cmds[0].(*redis.IntCmd).Val() is the count

_, err = rdb.TxPipelined(ctx, func(pipe redis.Pipeliner) error {
    pipe.DecrBy(ctx, "stock:pen", 3)
    pipe.RPush(ctx, "orders", "pen:3")
    return nil
})                                   // wrapped in MULTI and EXEC
```

`rdb.Watch(ctx, fn, "acct:ana")` runs `fn` with the key watched on a dedicated connection; if `EXEC` fails because the key changed, it returns `redis.TxFailedErr` and the caller retries, the loop from [[transactions]]. The stack modules are methods on the client too: `rdb.JSONSet`, `rdb.FTSearch`, `rdb.TSAdd`, `rdb.BFAdd` and so on.

## StackExchange.Redis and NRedisStack

In .NET, **StackExchange.Redis** is the base client and **NRedisStack**, the one the docs cover, builds on it to add the stack modules. A `ConnectionMultiplexer` is created once per application and shared; like node-redis it multiplexes all commands over its connections. `GetDatabase()` returns a cheap `IDatabase` to call commands on:

```csharp
using StackExchange.Redis;
using NRedisStack;
using NRedisStack.RedisStackCommands;

var muxer = ConnectionMultiplexer.Connect("localhost:6379");
IDatabase db = muxer.GetDatabase();

db.StringSet("app:greeting", "hello", TimeSpan.FromSeconds(60), When.NotExists);  // SET ... EX 60 NX
string? greeting = db.StringGet("app:greeting");
db.HashSet("user:7", new HashEntry[] { new("name", "Ines"), new("country", "PT") });
long hits = await db.StringIncrementAsync("app:hits");

db.JSON().Set("app:user:1", "$", new { name = "Ada", visits = 0 });   // NRedisStack
var results = db.FT().Search("app:products", new NRedisStack.Search.Query("@category:{office}"));
```

Method names follow the data type (`StringSet`, `HashGetAll`, `SortedSetAdd`) rather than the command name, and each has an `Async` twin.

## Conditions instead of WATCH

Because the multiplexer shares connections, StackExchange.Redis cannot let a caller run `WATCH` and then arbitrary commands. Transactions state their **conditions** up front instead; the library turns them into `WATCH` plus checks, and the transaction runs only if all hold:

```csharp
var tx = db.CreateTransaction();
tx.AddCondition(Condition.HashNotExists("user:8", "name"));
_ = tx.HashSetAsync("user:8", new HashEntry[] { new("name", "Rui") });
_ = tx.StringIncrementAsync("users:count");
bool committed = await tx.ExecuteAsync();   // false if the condition failed
```

`Condition.KeyExists`, `StringEqual`, `HashEqual`, `ListLengthEqual` and others cover the checks most `WATCH` loops make. `CreateBatch()` is a plain pipeline without `MULTI`.

```mistakes
- **Treating redis.Nil as a failure in Go.** It only means the key does not exist.
- **Creating a ConnectionMultiplexer per request in .NET.** It is expensive and meant to be shared for the application's lifetime.
- **Looking for WATCH in StackExchange.Redis.** Use transaction conditions.
- **Ignoring the context in go-redis.** Pass one with a deadline so a slow server cannot hang a request.
```

## Practice

```quiz
id: gd-nil
question: In go-redis, what does rdb.Get(ctx, "missing").Result() return?
options:
  - An empty string and nil
  - text: An empty string and the error redis.Nil
    correct: true
  - A panic
  - A nil pointer
explain: Check for redis.Nil before treating an error as a failure.
```

```quiz
id: gd-tx
question: Which go-redis call wraps queued commands in MULTI and EXEC?
options:
  - Pipelined
  - text: TxPipelined
    correct: true
  - Watch alone
  - Do
explain: Pipelined sends them without a transaction.
```

```quiz
id: gd-muxer
question: How should a .NET application use ConnectionMultiplexer?
options:
  - One per request
  - One per thread
  - text: One for the whole application, shared
    correct: true
  - One per command
explain: It multiplexes, like node-redis.
```

```quiz
id: gd-condition
question: How does StackExchange.Redis do what a WATCH loop does elsewhere?
options:
  - It sends WATCH from any call
  - text: Transactions declare conditions, and ExecuteAsync returns false when one fails
    correct: true
  - With Lua only
  - It cannot
explain: The multiplexer cannot hand a caller a private connection to WATCH on.
```

```quiz
id: gd-nredisstack
question: What does NRedisStack add to StackExchange.Redis?
options:
  - Connection pooling
  - text: APIs for the stack modules, such as db.JSON() and db.FT()
    correct: true
  - RESP3
  - TLS
explain: The base client covers the core commands.
```

```task
id: gd-translate
title: Replay a .NET call
goal: |
  A C# service runs this. Send the same commands with `redis-cli`:

  ~~~csharp
  db.SortedSetAdd("lab:gd:board", new SortedSetEntry[] { new("ana", 30), new("bo", 20) });
  db.SortedSetIncrement("lab:gd:board", "bo", 15);
  ~~~
setup: |
  redis-cli DEL lab:gd:board >/dev/null
hints:
  - "`SortedSetAdd` is `ZADD` and `SortedSetIncrement` is `ZINCRBY`."
checks:
  - name: bo leads with 35
    run: redis-cli ZRANGE lab:gd:board 0 -1 REV WITHSCORES
    expect: |
      bo
      35
      ana
      30
solution: |
  redis-cli ZADD lab:gd:board 30 ana 20 bo
  redis-cli ZINCRBY lab:gd:board 15 bo
```
