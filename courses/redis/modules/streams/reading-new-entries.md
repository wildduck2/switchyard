---
id: reading-new-entries
title: Reading new entries
summary: "XREAD reads entries after an ID from one or several streams, and with BLOCK it waits for new ones, which turns a stream into a live feed. Use $ for 'only what arrives from now', + for the last entry, COUNT and the 8.10 MAXCOUNT and MAXSIZE caps, and keep your own position as you go."
minutes: 35
objectives:
  - Read entries after an ID from several streams with `XREAD`
  - Wait for new entries with `BLOCK`, and start from now with `$`
  - Read the last entry of each stream with `+`
  - Cap a reply with `COUNT`, and with the 8.10 `MAXCOUNT` and `MAXSIZE` across streams
  - Say how XREAD differs from consumer groups
sources:
  - title: "XREAD"
    url: https://redis.io/docs/latest/commands/xread/
  - title: "What's new in Redis 8.10"
    url: https://redis.io/docs/latest/develop/whats-new/8-10/
---

## XREAD

`XREAD [COUNT n] STREAMS key [key ...] id [id ...]` returns the entries with IDs **greater than** each given ID. The keys come first, then one ID per key:

```console runnable
$ redis-cli XADD feed:a '*' msg a1
"1794567227964-0"

$ redis-cli XADD feed:b '*' msg b1
"1794567227966-0"

$ redis-cli XADD feed:a '*' msg a2
"1794567227968-0"

$ redis-cli XREAD STREAMS feed:a feed:b 0 0
1) 1) "feed:a"
   2) 1) 1) "1794567227964-0"
         2) 1) "msg"
            2) "a1"
      2) 1) "1794567227968-0"
         2) 1) "msg"
            2) "a2"
2) 1) "feed:b"
   2) 1) 1) "1794567227966-0"
         2) 1) "msg"
            2) "b1"
```

ID 0 means "from the beginning". The reply groups entries by stream. A reader keeps the last ID it saw for each stream and passes it next time, getting only what is new: that is how many independent readers follow one stream, each at its own pace, without the server tracking them.

## BLOCK: wait for new entries

With `BLOCK ms`, `XREAD` waits up to that many milliseconds if nothing is newer, then returns nil. The special ID `$` means "the last ID in the stream right now", so `BLOCK` with `$` waits only for entries added after the call:

```console runnable
$ (redis-cli XREAD BLOCK 5000 STREAMS feed:a '$' > ~/lab/live.txt) &

$ until redis-cli CLIENT LIST | grep -q 'cmd=xread'; do sleep 0.05; done

$ redis-cli XADD feed:a '*' msg a3
"1794567227976-0"

$ wait; cat ~/lab/live.txt
feed:a
1794567227976-0
msg
a3
```

The waiting reader woke when `a3` arrived and returned only it. Unlike `BLPOP`, every client waiting on a stream receives the new entry: a stream fans out to all its readers. `BLOCK 0` waits for ever, which a lesson never types, and a reader in a program loops with a finite block.

Use `$` only for the first call: on the next one, pass the last ID received, or entries added between the two calls are missed.

## +: the last entry

`+` as the ID returns each stream's last entry (7.4), which saves an `XREVRANGE` per stream:

```console runnable
$ redis-cli XREAD STREAMS feed:a feed:b + +
1) 1) "feed:a"
   2) 1) 1) "1794567227976-0"
         2) 1) "msg"
            2) "a3"
2) 1) "feed:b"
   2) 1) 1) "1794567227966-0"
         2) 1) "msg"
            2) "b1"
```

## Caps: COUNT, MAXCOUNT, MAXSIZE

`COUNT n` caps the entries returned **per stream**. Redis 8.10 added caps on the reply **as a whole**, across all the streams read:

- **`MAXCOUNT n`**: at most n entries in total; it must be at least `COUNT`.
- **`MAXSIZE bytes`**: stop adding entries once the reply reaches about that size.

```console runnable
$ redis-cli XREAD COUNT 2 MAXCOUNT 3 STREAMS feed:a feed:b 0 0
1) 1) "feed:a"
   2) 1) 1) "1794567227964-0"
         2) 1) "msg"
            2) "a1"
      2) 1) "1794567227968-0"
         2) 1) "msg"
            2) "a2"
2) 1) "feed:b"
   2) 1) 1) "1794567227966-0"
         2) 1) "msg"
            2) "b1"

$ redis-cli XREAD COUNT 2 MAXCOUNT 1 STREAMS feed:a 0
(error) ERR MAXCOUNT must be greater than or equal to COUNT
```

Two from `feed:a` and one from `feed:b`: three in total. A `MAXCOUNT` below `COUNT` is refused. These caps keep one reader from pulling a huge reply out of many busy streams at once.

## XREAD or a consumer group?

`XREAD` gives each reader **every** entry; the server remembers nothing about readers, and the reader keeps its own position. When a set of workers should **share** the entries, each one handled by one worker, with acknowledgements and retries, use a consumer group, the next module.

```mistakes
- **Passing $ on every call.** Entries added between calls are missed; pass the last ID received.
- **Putting the IDs before the keys.** STREAMS takes all keys, then all IDs.
- **Expecting a blocked XREAD to take the entry away from other readers.** Every reader gets it.
- **Using BLOCK 0 in a worker.** Use a finite block and loop.
- **Setting MAXCOUNT below COUNT.** It is refused.
```

## Practice

```quiz
id: rn-dollar
question: What does $ mean as an ID in XREAD?
options:
  - The first entry
  - text: The stream's last ID at the time of the call, so only later entries are returned
    correct: true
  - Every entry
  - The newest entry itself
explain: + returns the newest entry itself.
```

```quiz
id: rn-fanout
question: Two clients wait in XREAD BLOCK on the same stream, and one entry is added. Who gets it?
options:
  - The one that waited longest
  - text: Both
    correct: true
  - Neither until it is acknowledged
  - A random one
explain: Streams fan out; lists hand each element to one client.
```

```task
id: rn-follow
title: Follow from a position
goal: |
  The stream `chat` has entries. You last read the entry with ID `1-2`. Write the IDs of every entry after it to `~/lab/new.txt`, one per line, using XREAD.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL chat >/dev/null
  redis-cli XADD chat 1-1 m a >/dev/null
  redis-cli XADD chat 1-2 m b >/dev/null
  redis-cli XADD chat 1-3 m c >/dev/null
  redis-cli XADD chat 2-0 m d >/dev/null
hints:
  - "`redis-cli --raw XREAD STREAMS chat 1-2` prints the stream name, then each ID and its fields."
  - "Keep the ID lines with `grep -E '^[0-9]+-[0-9]+$'`."
checks:
  - name: new.txt has 1-3 and 2-0
    run: cat /home/learner/lab/new.txt
    expect: |
      1-3
      2-0
solution: |
  redis-cli --raw XREAD STREAMS chat 1-2 | grep -E '^[0-9]+-[0-9]+$' > ~/lab/new.txt
```
