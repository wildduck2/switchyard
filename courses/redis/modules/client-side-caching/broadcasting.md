---
id: broadcasting
title: Broadcasting, limits and races
summary: "Trade server memory for messages with broadcasting mode: BCAST with PREFIX sends an invalidation for every change under a prefix, read or not. See what tracking costs the server in INFO, cap it with tracking-table-max-keys, and handle the races and failures that make a local cache wrong: in-flight reads, lost connections and broken redirects."
minutes: 30
objectives:
  - Track by prefix with `BCAST` and `PREFIX`, and know when broadcasting beats the default mode
  - Read the tracking counters in `INFO` and cap the table with `tracking-table-max-keys`
  - Explain the in-flight read race and the placeholder that prevents it
  - Drop the local cache when the connection or the redirect is lost, and bound entries with a TTL
sources:
  - title: "Client-side caching reference"
    url: https://redis.io/docs/latest/develop/reference/client-side-caching/
  - title: "CLIENT TRACKING"
    url: https://redis.io/docs/latest/commands/client-tracking/
---

## Setup

The same background subscriber as in the previous lesson collects invalidations in `inv.out`:

```console runnable
$ redis-cli CLIENT KILL TYPE pubsub > /dev/null; (timeout 600 redis-cli SUBSCRIBE __redis__:invalidate < /dev/null >> inv.out 2> /dev/null &); until [ "$(redis-cli PUBSUB NUMSUB __redis__:invalidate | tail -1)" = 1 ]; do sleep 0.1; done

$ id=$(redis-cli CLIENT LIST TYPE pubsub | grep -o '^id=[0-9]*' | cut -d= -f2); : > inv.out
```

## Broadcasting mode

In the default mode the server remembers every key every tracking client has read. With many clients and many keys that table grows large. **Broadcasting** mode, `BCAST`, remembers nothing per key: the client registers key **prefixes**, and the server sends an invalidation for every change to a key under a prefix, whether the client ever read it or not:

```console runnable
$ printf "CLIENT TRACKING ON REDIRECT $id BCAST PREFIX app:cfg: PREFIX app:flag:\nSET app:cfg:theme dark\nSET app:flag:beta 1\nSET app:other 1\nCLIENT TRACKINGINFO\n" | redis-cli
OK
OK
OK
OK
1) "flags"
2) 1) "on"
   2) "bcast"
3) "redirect"
4) (integer) 14
5) "prefixes"
6) 1) "app:cfg:"
   2) "app:flag:"

$ cat inv.out
message
__redis__:invalidate
app:cfg:theme
message
__redis__:invalidate
app:flag:beta
```

Nothing was read, yet both writes under the prefixes were announced; `app:other` matched no prefix. Unlike the default mode, a key keeps sending messages for every change, not just the first after a read. `CLIENT TRACKINGINFO` lists the prefixes. `BCAST` without any `PREFIX` broadcasts every key in the server.

A connection's prefixes must not overlap, since one write would otherwise be reported twice; `PREFIX` without `BCAST` is an error:

```console runnable
$ printf "CLIENT TRACKING ON BCAST PREFIX app:cfg:\nCLIENT TRACKING ON BCAST PREFIX app:cfg:theme\nCLIENT TRACKING ON PREFIX app:\n" | redis-cli
OK
(error) ERR Prefix 'app:cfg:theme' overlaps with an existing prefix 'app:cfg:'. Prefixes for a single client must not overlap.
(error) ERR PREFIX option requires BCAST mode to be enabled
```

Which mode to use:

| | Default | `BCAST` |
|---|---|---|
| Server memory | One entry per key read, per client | One entry per prefix |
| Messages | Only for keys this client read, once per read | Every change under the prefix |
| Good for | Large keyspaces where each client reads a small part | Small, hot sets that every client caches, such as configuration and flags |

## What tracking costs the server

`INFO` reports the invalidation table: `tracking_total_keys` is the number of keys tracked, `tracking_total_items` the key and client pairs, `tracking_total_prefixes` the broadcast prefixes, and `tracking_clients` the connections with tracking on. `tracking-table-max-keys` caps the table; when it is full the server evicts keys from it and, so no client keeps a copy it can no longer invalidate, sends invalidations for the evicted keys. Here the cap is set to 3 for a moment, and one connection reads five users:

```console runnable
$ redis-cli CONFIG SET tracking-table-max-keys 3
OK

$ : > inv.out

$ printf "CLIENT TRACKING ON REDIRECT $id\nHGET user:1 name\nHGET user:2 name\nHGET user:3 name\nHGET user:4 name\nHGET user:5 name\nINFO clients\nINFO stats\n" | redis-cli | grep -a 'Tara\|Priya\|Quinn\|Wen\|^tracking'
Tara Fischer
Tara Okafor
Priya Diallo
Quinn Sato
Wen Haddad
tracking_clients:1
tracking_total_keys:3
tracking_total_items:3
tracking_total_prefixes:0

$ grep -c '^user:' inv.out
2

$ redis-cli CONFIG SET tracking-table-max-keys 1000000
OK
```

The table never passed 3 keys: reading the fourth and fifth users evicted two others, and the subscriber received two invalidations for keys nobody had changed. The client drops those copies and reads them again if needed. The default cap is 1,000,000; a value of 0 means no cap. A cap set too low turns into a stream of needless invalidations and re-reads.

## The in-flight race

The order of events between two connections can leave a stale value in the cache. With a redirect connection:

```text
data connection                  invalidation connection
  GET k  ------------>
                                 another client: SET k 2
                                 <-- invalidate k    (cache has no k yet: nothing to drop)
  <------------ 1   (old value, sent before the SET)
  cache k = 1   STALE until the next change
```

The fix from the docs: before sending the read, put a placeholder for `k` in the local cache, say "loading". An invalidation that arrives meanwhile deletes the placeholder; when the reply arrives, store it only if the placeholder is still there. Over RESP3 on a single connection, the server writes replies and pushes in order, so a client that processes them in order does not have this race.

## When the cache must be dropped

A local cache is only as good as the stream of invalidations. Whenever that stream may have gaps, the cache must be emptied:

- **The connection drops.** Invalidations sent while it was down are lost. On reconnect, empty the cache and turn tracking on again.
- **The redirect breaks.** If the subscriber connection dies, a RESP3 tracking connection receives a `tracking-redir-broken` push the next time there is something to invalidate; a RESP2 one learns nothing, so clients check their redirect connection's health.
- **A null invalidation arrives.** A flush happened; empty everything.

Even with all of this, give cached entries a **TTL** as a safety net, and cap the cache's size with an eviction policy. Cache keys that are read often and changed rarely; a key changed on every request gains nothing.

```mistakes
- **Using BCAST with an empty prefix on a busy server.** Every write in the server becomes a message to every such client.
- **Overlapping prefixes.** They are refused; pick prefixes that do not contain each other.
- **Keeping the cache across a reconnect.** Invalidations sent while disconnected are lost.
- **Storing a reply that raced an invalidation.** Use a placeholder, or RESP3 on one connection.
- **Setting tracking-table-max-keys very low.** It causes invalidations of unchanged keys and a storm of re-reads.
```

## Practice

```quiz
id: bc-mode
question: Every application server caches the same 50 feature flags under flag:. Which tracking mode fits?
options:
  - The default mode
  - text: 'BCAST with PREFIX flag:'
    correct: true
  - OPTIN
  - NOLOOP
explain: A small hot set that every client caches; broadcasting needs no per-key table.
```

```quiz
id: bc-unread
question: In BCAST mode, does a client get an invalidation for a key under its prefix that it never read?
options:
  - No
  - text: Yes, for every change under the prefix
    correct: true
  - Only once
  - Only with OPTIN
explain: Broadcasting does not record reads.
```

```quiz
id: bc-evict
question: The invalidation table reaches tracking-table-max-keys. What does the server do?
options:
  - Refuses new reads
  - Stops tracking new keys silently
  - text: Evicts keys from the table and sends invalidations for them
    correct: true
  - Turns tracking off
explain: So no client keeps a copy the server can no longer invalidate.
```

```quiz
id: bc-race
question: How does a client avoid caching an old value whose invalidation arrived before the reply?
options:
  - It sleeps before caching
  - text: It stores a placeholder before the read and caches the reply only if the placeholder survived
    correct: true
  - It uses NOLOOP
  - It uses OPTOUT
explain: An invalidation that arrives first deletes the placeholder.
```

```quiz
id: bc-reconnect
question: A tracking client reconnects after a network drop. What must it do with its local cache?
options:
  - Keep it
  - text: Empty it, and turn tracking on again
    correct: true
  - Re-read every key
  - Nothing over RESP3
explain: Invalidations sent while it was disconnected are lost.
```

```task
id: bc-flags
title: Broadcast the flags
goal: |
  Start a subscriber on `__redis__:invalidate` in the background writing to `/home/learner/lab/flags.txt` (with `timeout 600`). In one `redis-cli` session, turn on broadcasting tracking redirected to it for the prefix `flag:`, then set `flag:beta` to `on` and `flag:dark` to `off`, without reading either. The file must hold invalidations for both keys.
setup: |
  redis-cli CLIENT KILL TYPE pubsub >/dev/null 2>&1 || true
  rm -f /home/learner/lab/flags.txt
  mkdir -p /home/learner/lab
  chown learner:learner /home/learner/lab
  redis-cli DEL flag:beta flag:dark >/dev/null
hints:
  - "Start the subscriber as in the lesson, and find its id with `CLIENT LIST TYPE pubsub`."
  - "`CLIENT TRACKING ON REDIRECT $id BCAST PREFIX flag:`"
checks:
  - name: both flags were invalidated
    run: i=0; until [ "$(grep -c '^flag:' /home/learner/lab/flags.txt 2>/dev/null)" = 2 ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; grep '^flag:' /home/learner/lab/flags.txt | sort
    expect: |
      flag:beta
      flag:dark
  - name: the flags are set
    run: redis-cli MGET flag:beta flag:dark
    expect: |
      on
      off
solution: |
  (timeout 600 redis-cli SUBSCRIBE __redis__:invalidate < /dev/null >> ~/lab/flags.txt 2> /dev/null &); until [ "$(redis-cli PUBSUB NUMSUB __redis__:invalidate | tail -1)" = 1 ]; do sleep 0.1; done
  id=$(redis-cli CLIENT LIST TYPE pubsub | grep -o '^id=[0-9]*' | cut -d= -f2)
  printf "CLIENT TRACKING ON REDIRECT $id BCAST PREFIX flag:\nSET flag:beta on\nSET flag:dark off\n" | redis-cli
```
