---
id: tracking
title: Tracking and invalidation
summary: "Keep a copy of hot values in the application's own memory and let Redis say when they go stale. Turn on CLIENT TRACKING, watch invalidation messages arrive over RESP3 and over the __redis__:invalidate channel with REDIRECT, and control what is tracked with NOLOOP, OPTIN, OPTOUT and CLIENT CACHING. Inspect a connection with CLIENT TRACKINGINFO and CLIENT GETREDIR."
minutes: 40
objectives:
  - Explain server-assisted client-side caching and the server's invalidation table
  - Turn on tracking and read a RESP3 `invalidate` push
  - Receive invalidations on a second connection with `REDIRECT` and the `__redis__:invalidate` channel
  - Show that a key is invalidated once, and that a flush invalidates everything
  - Choose what is tracked with `NOLOOP`, `OPTIN`, `OPTOUT` and `CLIENT CACHING`
  - Inspect a connection with `CLIENT TRACKINGINFO` and `CLIENT GETREDIR`
sources:
  - title: "Client-side caching reference"
    url: https://redis.io/docs/latest/develop/reference/client-side-caching/
  - title: "Client-side caching introduction"
    url: https://redis.io/docs/latest/develop/clients/client-side-caching/
  - title: "CLIENT TRACKING"
    url: https://redis.io/docs/latest/commands/client-tracking/
  - title: "CLIENT CACHING"
    url: https://redis.io/docs/latest/commands/client-caching/
  - title: "CLIENT GETREDIR"
    url: https://redis.io/docs/latest/commands/client-getredir/
  - title: "CLIENT TRACKINGINFO"
    url: https://redis.io/docs/latest/commands/client-trackinginfo/
---

## Why cache in the client

A Redis read on the same machine takes tens of microseconds, most of it the round trip. Reading a value from the application's own memory takes nanoseconds. For a value read thousands of times a second and changed rarely, such as a feature flag, a price or a user's profile, keeping a local copy is a large win.

The hard part is staleness: when another process changes the key, every local copy is wrong. **Client-side caching** in Redis solves that with the server's help. A connection turns on **tracking**; the server then remembers which keys that connection has read, in its **invalidation table**, and when one of those keys changes it sends the connection an **invalidation message** naming the key. The client drops its copy and reads the key again next time.

```text
app (local cache)          Redis
  GET app:price  ------->  remembers: this client read app:price
  <-------- 10
  (serves 10 locally, no round trips)
                           another client: SET app:price 12
  <-------- invalidate [app:price]
  (drops app:price; the next read goes to Redis)
```

## Tracking over RESP3

The command is `CLIENT TRACKING ON`. Over RESP3 ([[resp-protocol]]), invalidations arrive on the same connection as **push** messages, interleaved with replies. `redis-cli` hides pushes when its input is piped, so `nc` shows the raw protocol here. This one connection switches to RESP3, turns on tracking, reads a key, changes it, and pings:

```console runnable
$ redis-cli SET app:price 10
OK

$ printf 'HELLO 3\r\nCLIENT TRACKING ON\r\nGET app:price\r\nSET app:price 12\r\nPING\r\n' | nc -q1 localhost 6379 | tr -d '\r' | sed -n '/^+OK/,$p'
+OK
$2
10
+OK
>2
$10
invalidate
*1
$9
app:price
+PONG
```

The `sed` skips the long `HELLO` reply. Then: `+OK` for `CLIENT TRACKING`, `10` for the `GET`, `+OK` for the `SET`, and then `>2`, a push of two elements: the word `invalidate` and an array of the keys that changed, here `app:price`. The connection was told about its own write; the client must not trust a cached `app:price` any longer. `+PONG` shows normal replies carry on after a push.

## Tracking with a redirect

A RESP2 connection cannot receive pushes. Instead, tracking can be **redirected** to another connection, which subscribes to the special channel `__redis__:invalidate` ([[pub-sub]]); the invalidations arrive there as ordinary messages. Clients also use this to keep invalidations off the connection that runs commands.

Start a subscriber in the background, writing to `inv.out`, and find its client id:

```console runnable
$ redis-cli CLIENT KILL TYPE pubsub > /dev/null; (timeout 600 redis-cli SUBSCRIBE __redis__:invalidate < /dev/null >> inv.out 2> /dev/null &); until [ "$(redis-cli PUBSUB NUMSUB __redis__:invalidate | tail -1)" = 1 ]; do sleep 0.1; done

$ id=$(redis-cli CLIENT LIST TYPE pubsub | grep -o '^id=[0-9]*' | cut -d= -f2); echo $id
16

$ : > inv.out
```

The first line ends any old subscribers, starts one for up to 10 minutes and waits until it is listening. `: > inv.out` empties the file; the subscriber appends, so its later output lands at the start of the file again.

Now one connection turns on tracking with `REDIRECT` to that id, reads two keys, then writes one of them twice:

```console runnable
$ printf "CLIENT TRACKING ON REDIRECT $id\nCLIENT GETREDIR\nGET app:price\nHGET user:1 name\nSET app:price 13\nSET app:price 14\n" | redis-cli
OK
(integer) 16
"12"
"Tara Fischer"
OK
OK

$ cat inv.out
message
__redis__:invalidate
app:price
```

`CLIENT GETREDIR` returns the id invalidations go to. The subscriber received one message naming `app:price`, not two. The invalidation table forgets a key for a connection once it has told it: after the first `SET` the local copy is gone, so there is nothing to invalidate on the second. The client reads the key again when it needs it, and that read tracks it again. `user:1` was read but not changed, so no message for it.

Tracking ends when the connection closes; this one closed at the end of its input.

## A flush invalidates everything

`FLUSHDB` and `FLUSHALL` do not list keys. They send one invalidation with a null key list, meaning "drop your whole cache":

```console runnable
$ : > inv.out

$ printf "CLIENT TRACKING ON REDIRECT $id\nGET app:price\nSELECT 9\nFLUSHDB\n" | redis-cli
OK
"14"
OK
OK

$ cat -A inv.out
message$
__redis__:invalidate$
$
```

The flush emptied database 9, which held none of the tracked keys, yet the null invalidation went out anyway: tracking does not record which database a key lives in, so a flush of any database clears every cache. `cat -A` marks line ends with `$`, showing the empty payload line.

## NOLOOP

A connection that writes a key it has cached already knows the new value. `NOLOOP` stops the server sending it invalidations for its own writes; changes from other connections still arrive:

```console runnable
$ : > inv.out

$ printf "CLIENT TRACKING ON REDIRECT $id NOLOOP\nGET app:price\nSET app:price 15\n" | redis-cli; redis-cli SET app:price 16; cat inv.out
OK
"14"
OK
OK
```

No message: the only write while that connection tracked `app:price` was its own. The `SET` to 16 came after it had closed.

## Choosing what to track: OPTIN and OPTOUT

By default every key a tracking connection reads goes into the table, which costs server memory and sends invalidations for values the client never meant to cache. Two modes let the client choose, using `CLIENT CACHING` just before a read:

- `OPTIN`: nothing is tracked unless the command right before the read was `CLIENT CACHING YES`.
- `OPTOUT`: everything is tracked except a read right after `CLIENT CACHING NO`.

```console runnable
$ : > inv.out

$ printf "CLIENT TRACKING ON REDIRECT $id OPTIN\nGET app:a\nCLIENT CACHING YES\nGET app:b\nSET app:a 2\nSET app:b 2\n" | redis-cli
OK
(nil)
OK
(nil)
OK
OK

$ cat inv.out
message
__redis__:invalidate
app:b
```

Only `app:b`, read just after `CLIENT CACHING YES`, was tracked; changing `app:a` sent nothing. (`app:a` and `app:b` did not exist yet, so both reads returned `(nil)`. Tracking a missing key works too: the client can cache "not found".) `OPTOUT` is the mirror image:

```console runnable
$ : > inv.out

$ printf "CLIENT TRACKING ON REDIRECT $id OPTOUT\nCLIENT CACHING NO\nGET app:a\nGET app:b\nSET app:a 3\nSET app:b 3\n" | redis-cli
OK
OK
"2"
"2"
OK
OK

$ cat inv.out
message
__redis__:invalidate
app:b
```

`CLIENT CACHING` is refused outside these modes, and the two modes exclude each other:

```console runnable
$ printf "CLIENT CACHING YES\nCLIENT TRACKING ON OPTIN OPTOUT\n" | redis-cli
(error) ERR CLIENT CACHING can be called only when the client is in tracking mode with OPTIN or OPTOUT mode enabled
(error) ERR You can't specify both OPTIN mode and OPTOUT mode
```

## Inspecting a connection

`CLIENT TRACKINGINFO` reports a connection's tracking state: its flags, its redirect id and, for broadcasting (the next lesson), its prefixes. `CLIENT GETREDIR` returns just the redirect: `-1` when tracking is off, `0` when it is on without a redirect:

```console runnable
$ printf "CLIENT GETREDIR\nCLIENT TRACKING ON\nCLIENT GETREDIR\nCLIENT TRACKING ON REDIRECT $id OPTIN NOLOOP\nCLIENT TRACKINGINFO\n" | redis-cli
(integer) -1
OK
(integer) 0
OK
1) "flags"
2) 1) "on"
   2) "optin"
   3) "noloop"
3) "redirect"
4) (integer) 16
5) "prefixes"
6) (empty array)
```

In `CLIENT LIST` ([[resp-protocol]]), a tracking connection shows the flag `t` and its redirect in `redir=`. If the redirect connection goes away, a RESP3 tracking connection receives a `tracking-redir-broken` push the next time the server has an invalidation for it. It should then drop its cache and set up tracking again.

```mistakes
- **Caching without tracking.** A local copy with nothing to invalidate it is stale until its TTL runs out.
- **Expecting a message for every write.** A key is invalidated once; it is tracked again only when read again.
- **Forgetting that a flush clears everything.** A null invalidation means drop the whole local cache.
- **Using CLIENT CACHING without OPTIN or OPTOUT.** It is an error.
- **Redirecting to a connection that is not subscribed.** Over RESP2 the target must subscribe to `__redis__:invalidate`, or the messages go nowhere.
```

## Practice

```quiz
id: tr-once
question: A tracking connection reads k, then another client writes k three times. How many invalidations does the connection get?
options:
  - Three
  - text: One; k is tracked again only when the connection reads it again
    correct: true
  - None
  - One per database
explain: The invalidation table forgets a key for a connection once it has been invalidated.
```

```quiz
id: tr-redirect
question: How does a RESP2 connection receive invalidations?
options:
  - As push messages
  - text: Through another connection subscribed to __redis__:invalidate, named with REDIRECT
    correct: true
  - By polling CLIENT TRACKINGINFO
  - It cannot use tracking
explain: RESP2 has no pushes, so invalidations travel as pub/sub messages.
```

```quiz
id: tr-optin
question: Under OPTIN, which reads are tracked?
options:
  - All reads
  - text: Only a read right after CLIENT CACHING YES
    correct: true
  - Only reads of keys with a TTL
  - None
explain: OPTOUT is the opposite, with CLIENT CACHING NO.
```

```quiz
id: tr-flush
question: What does a tracking client receive when another client runs FLUSHDB on a different database?
options:
  - Nothing
  - text: One invalidation with a null key list, meaning drop the whole cache
    correct: true
  - One invalidation per key
  - An error
explain: Tracking does not record databases, so any flush invalidates everything.
```

```quiz
id: tr-getredir
question: What does CLIENT GETREDIR return on a connection that tracks over RESP3 without a redirect?
options:
  - "-1"
  - text: "0"
    correct: true
  - Its own id
  - nil
explain: '-1 means tracking is off.'
```

```task
id: tr-capture
title: Catch an invalidation
goal: |
  Start a subscriber on `__redis__:invalidate` in the background writing to `/home/learner/lab/inv.txt` (use `timeout 600` so it ends by itself). Then, in one `redis-cli` session, turn on tracking redirected to that subscriber, read `app:stock`, and set `app:stock` to `41`. The file must end up holding an invalidation for `app:stock`.
setup: |
  redis-cli CLIENT KILL TYPE pubsub >/dev/null 2>&1 || true
  rm -rf /home/learner/lab/inv.txt
  mkdir -p /home/learner/lab
  chown learner:learner /home/learner/lab
  redis-cli SET app:stock 40 >/dev/null
hints:
  - "`(timeout 600 redis-cli SUBSCRIBE __redis__:invalidate < /dev/null >> ~/lab/inv.txt &)` then wait until `PUBSUB NUMSUB __redis__:invalidate` reports 1."
  - "`id=$(redis-cli CLIENT LIST TYPE pubsub | grep -o '^id=[0-9]*' | cut -d= -f2)`"
  - "`printf \"CLIENT TRACKING ON REDIRECT $id\\nGET app:stock\\nSET app:stock 41\\n\" | redis-cli`"
checks:
  - name: the file holds the invalidation
    run: i=0; until grep -qx app:stock /home/learner/lab/inv.txt 2>/dev/null || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; grep -A1 -x '__redis__:invalidate' /home/learner/lab/inv.txt | grep -x app:stock
    expect: app:stock
  - name: the value changed
    run: redis-cli GET app:stock
    expect: "41"
solution: |
  (timeout 600 redis-cli SUBSCRIBE __redis__:invalidate < /dev/null >> ~/lab/inv.txt 2> /dev/null &); until [ "$(redis-cli PUBSUB NUMSUB __redis__:invalidate | tail -1)" = 1 ]; do sleep 0.1; done
  id=$(redis-cli CLIENT LIST TYPE pubsub | grep -o '^id=[0-9]*' | cut -d= -f2)
  printf "CLIENT TRACKING ON REDIRECT $id\nGET app:stock\nSET app:stock 41\n" | redis-cli
```
