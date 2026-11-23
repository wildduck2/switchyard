---
id: strings-and-expiry
title: "Strings and expiry"
summary: "Build the keyspace commands on a hash table: GET, SET, DEL, INCR, and keys that expire, swept both lazily on access and actively in the background."
minutes: 24
objectives:
  - "Implement GET, SET, DEL, EXISTS and INCR over a hash-table keyspace"
  - "Give a key a time to live and expire it lazily when it is next touched"
  - "Sweep a bounded slice of expiring keys each loop tick so dead keys do not pile up"
sources:
  - title: "Redis key expiration"
    url: https://redis.io/docs/latest/develop/use/keyspace/
  - title: "clock_gettime(2)"
    url: https://man7.org/linux/man-pages/man2/clock_gettime.2.html
  - title: "cppreference: strtoll"
    url: https://en.cppreference.com/w/c/string/byte/strtol
resources:
  - title: "Redis EXPIRE command"
    url: https://redis.io/docs/latest/commands/expire/
    kind: reference
    note: "The semantics you are reproducing: a key with a deadline, removed on access or in the background."
---

The server can speak the protocol, and now it needs something to say. This lesson adds the string
commands and key expiry, which is where the keyspace itself takes shape. The keyspace is the hash
map from [[project-containers]] grown up, a `dict` mapping a binary-safe key to a tagged object, an
`robj`. The infrastructure is written for you, the `dict`, the object constructors, and lazy and
active expiry. Your job is the commands that drive it, and understanding the two ways a key dies.

## A key, an object, a reply

`db_set_obj`, `db_lookup` and `db_delete` are the keyspace. A command reads its arguments from the
parsed `command`, touches the keyspace, and writes a RESP reply into the client's output buffer.
`SET` builds a string object and stores it, and `GET` looks one up and either writes it as a bulk
string or writes nil. In the finished `commands.c`:

```c
static void cmd_get(client_ctx *c) {
    if (c->cmd->argc != 2) { wrongargs(c, "get"); return; }
    robj *o = typed(c, OBJ_STRING);              /* lookup + a WRONGTYPE check */
    if (o == (robj *)-1) return;                 /* a type error was already answered */
    if (!o) { reply_nil(OUT(c)); return; }        /* OUT(c) is &c->self->out, the reply buffer */
    reply_bulk(OUT(c), o->str.buf, o->str.len);
}
```

`typed` is the small guard every typed command uses. It looks up the key and, if the key holds a
different type, writes the `WRONGTYPE` error and tells the caller to stop. `INCR` shows why the
server, not the client, owns the number. It reads the current string, parses it with `strtoll`,
rejects a value that is not an integer, adds one, and writes it back. With the task below
finished, build the server and start it on port 7703 with `./prog 7703 &`, as in the RESP lesson:

```console
$ redis-cli -p 7703 set user:1 alice
OK
$ redis-cli -p 7703 get user:1
"alice"
$ redis-cli -p 7703 incr visits
(integer) 1
$ redis-cli -p 7703 incr visits
(integer) 2
```

In a terminal `redis-cli` dresses each reply by its RESP type. `OK` is a simple string, the quotes
mark a bulk string, and `(integer)` marks an integer reply. `visits` did not exist, so `INCR`
treated the missing key as zero and created it at one. That
default-to-zero rule is the command's, not the keyspace's, which is the kind of behaviour you are
here to get exactly right.

## Two ways a key dies

A key with a *time to live*, or TTL, has a deadline stored beside it, in a second dict mapping the
key to an expire time in milliseconds. `SET token xyz EX 60` stores the string and records "expire
60 seconds from now". The question is when the key actually goes away, and Redis uses two
mechanisms because neither alone is enough.

*Lazy expiry* happens on access. Every `db_lookup` checks the expire time first, and if the
deadline has passed, it deletes the key and reports it absent. A key past its deadline is never
seen as present. The start of `db_lookup` in `db.c`:

```c
robj *db_lookup(db *d, const char *key, size_t klen) {
    dictval ev;
    if (dict_get(d->expires, key, klen, &ev) && now_ms() >= (long long)ev.d) {
        db_delete(d, key, klen);       /* gone the moment it is touched */
        return nullptr;
    }
    ...
}
```

Lazy expiry is cheap and exact for keys you read, but a key that is written once and never read
again would sit in memory forever, holding its bytes after its deadline. So the event loop also
does *active expiry*. Each tick it sweeps a bounded slice of the expires table and drops what is
due. Bounded is the important word. You never walk the whole table in one pass, because that
would stall the loop. You check a slice, delete the dead ones, and come back next tick. The loop
calls the sweep every 100 ms with a limit of 20 entries, and a `static` cursor inside
`db_active_expire` remembers where the last sweep stopped, so successive ticks walk the whole
table and then wrap around to its start:

```c
int db_active_expire(db *d, long long now, int max_scan);   /* called every ~100 ms from the loop */
```

Together they cover both cases. A key you read dies the instant you touch it, and a key you forget
dies a few ticks after its deadline, once the sweep reaches it. Set a key to live 100
milliseconds, and it is gone by the time you ask again:

```console
$ redis-cli -p 7703 set flash gone PX 100; redis-cli -p 7703 pttl flash
OK
(integer) 97
$ sleep 0.2
$ redis-cli -p 7703 get flash
(nil)
$ redis-cli -p 7703 exists flash
(integer) 0
```

The `set` and the `pttl` share one line because typing a second command takes longer than 100
milliseconds. Even so, 3 of the 100 went to starting the second `redis-cli`. `(nil)` is how
`redis-cli` shows a nil reply in a terminal.

```quiz
id: expiry-why-both
question: "Why does the server need active expiry when lazy expiry already removes a key the moment it is accessed?"
options:
  - text: "A key that is written with a TTL and never read again would never be accessed, so lazy expiry alone would keep its memory forever past the deadline."
    correct: true
    why: "Lazy expiry only fires on access, and the background sweep reclaims keys nobody touches."
  - text: "Lazy expiry is not exact, so active expiry corrects the rounding."
    why: "Lazy expiry is exact for the keys it sees. The gap it leaves is keys that are never seen, not imprecision."
  - text: "Active expiry is faster than lazy expiry for keys that are read often."
    why: "For keys that are read, lazy expiry is already free. Active expiry exists for keys that are not read."
  - text: "The two mechanisms expire different data types."
    why: "Both apply to any key with a TTL regardless of type. The difference is accessed versus untouched keys."
explain: "Lazy expiry reclaims a key when something touches it, and active expiry reclaims keys nothing touches. A write-once key with a TTL needs the background sweep, or its memory is never freed."
```

```quiz
id: expiry-active-bounded
question: "Why does the active-expiry sweep scan only a bounded slice of the expires table each tick, instead of the whole table?"
options:
  - text: "The loop is single-threaded, and walking a huge table in one pass would block every client until it finished."
    correct: true
    why: "A bounded slice keeps each tick short so the one thread stays responsive, and the rest is swept on later ticks."
  - text: "Scanning the whole table would miss keys added during the scan."
    why: "A full scan would see all current keys. The reason to bound it is latency, not correctness."
  - text: "The expires table can only be read a few entries at a time."
    why: "The table can be iterated fully, and the server chooses not to in one tick to avoid a long stall."
  - text: "Bounding the scan saves memory."
    why: "The scan allocates little either way. The constraint is time on the single loop thread, not memory."
explain: "One thread serves every client, so any long operation is a stall for all of them. Active expiry checks a slice each tick and spreads the work out, trading a little delay in reclaiming a key for a loop that never freezes."
```

```task
id: build-strings
title: Implement the string and expiry commands
goal: |
  In `~/lab/project-server/server`, the keyspace and expiry infrastructure are built, but the
  string commands in `commands.c` are stubs. Implement them:

  - `SET key value [EX seconds | PX millis]`, which stores a string object and records a TTL if
    one is given
  - `GET`, `DEL` and `EXISTS`
  - `INCR` and `DECR`, which read the number with `strtoll`, treat a missing key as zero, reject a
    value that is not an integer, and store and return the result
  - `EXPIRE`, `PERSIST`, `TTL` and `PTTL` over the expires table

  Use `typed(c, OBJ_STRING)` so a command against a wrong-typed key answers `WRONGTYPE`. The check
  drives your server with `redis-cli` and watches a short-lived key disappear.
hints:
  - "A missing key in `INCR` is zero, and an end pointer from `strtoll` that does not land on the NUL means 'not an integer'."
  - "`SET ... EX n` records `now_ms() + n*1000`, and `PX n` records `now_ms() + n`."
  - "`TTL` returns -2 for a missing key, -1 for a key with no expire, else the seconds left."
folder: /home/learner/lab/project-server/server
setup: |
  @include shared/strings-and-expiry.sh
  prepare_strings_and_expiry
checks:
  - name: the server builds clean
    run: cy-build /home/learner/lab/project-server/server
    expect: ok
  - name: strings, counters and TTL all behave
    run: |
      D=/home/learner/lab/project-server/server
      cy-build "$D" >/dev/null 2>&1
      "$D/prog" 7703 >/dev/null 2>&1 &
      p=$!
      i=0; while [ $i -lt 30 ]; do redis-cli -p 7703 ping 2>/dev/null | grep -q PONG && break; i=$((i+1)); sleep 0.1; done
      redis-cli -p 7703 set user:1 alice
      redis-cli -p 7703 get user:1
      redis-cli -p 7703 incr visits
      redis-cli -p 7703 incr visits
      redis-cli -p 7703 set token xyz EX 60
      redis-cli -p 7703 ttl token
      redis-cli -p 7703 exists user:1 token missing
      redis-cli -p 7703 set flash gone PX 100
      sleep 0.3
      redis-cli -p 7703 exists flash
      kill $p 2>/dev/null
    expect: |
      OK
      alice
      1
      2
      OK
      60
      2
      OK
      0
solution: |
  @include shared/strings-and-expiry.sh
  solve_strings_and_expiry
  cd /home/learner/lab/project-server/server && cy-build .
```

````mistakes
`INCR` is a trap for a server that forgets the value is just bytes. The string is stored as text,
so you cannot add to it without parsing it first, and you must refuse a value that is not a whole
number instead of producing garbage:

```console
$ redis-cli -p 7703 set notanumber hello
OK
$ redis-cli -p 7703 incr notanumber
(error) ERR value is not an integer or out of range
```

`(error)` is `redis-cli` marking an error reply, the `-ERR ...` line your server wrote. `strtoll`
is how you tell. Parse the string, and if its end pointer does not land on the terminating NUL,
the value had trailing non-digits and is not an integer. Returning the error,
rather than silently treating `hello` as zero, is what keeps a counter honest and matches what
every real Redis client expects to see.
````
