---
id: sets
title: "Sets"
summary: "Add the set type: unordered, no duplicates, constant-time membership, built as a hash where the member is the key and there is no value."
minutes: 20
objectives:
  - "Implement SADD, SREM, SCARD, SISMEMBER and SMEMBERS on a hash of members"
  - "Store a member as the key with no value, so membership is a single dict lookup"
  - "Return the count of members actually added, not the number of arguments"
sources:
  - title: "Redis sets"
    url: https://redis.io/docs/latest/develop/data-types/sets/
  - title: "cppreference: hash tables and sets"
    url: https://en.cppreference.com/w/c/container
resources:
  - title: "Redis SADD command"
    url: https://redis.io/docs/latest/commands/sadd/
    kind: reference
    note: "The command whose return value (members added, not arguments given) you reproduce here."
---

A *set* is an unordered collection with no duplicates, and its defining operation is "is this
member present?" asked in constant time. You already have the structure for that, the `dict`. A set
is a hash where the member is the key and there is no value. Membership is one `dict_get`, adding
is one `dict_set`, and the no-duplicates rule comes free because a dict key is unique by
construction. This is a short lesson because the earlier work pays off. You are reusing the hash
map, not building a new structure.

## The member is the key

The set object holds a `dict`, and each member is stored as a key with a `nullptr` value. Nothing
lives in the value slot, because a set has no values, only membership. `SADD` checks whether the
member is already present and inserts only if not, so its return is the count of members it
really added. In the finished `commands.c`:

```c
static void cmd_sadd(client_ctx *c) {
    if (c->cmd->argc < 3) { wrongargs(c, "sadd"); return; }
    robj *o = typed(c, OBJ_SET);
    if (o == (robj *)-1) return;                 /* a type error was already answered */
    if (!o) { o = obj_set(); db_set_obj(c->d, c->cmd->argv[1], c->cmd->argl[1], o); }
    long long added = 0;
    for (int i = 2; i < c->cmd->argc; i++) {
        dictval ignore;
        if (!dict_get(o->set, c->cmd->argv[i], c->cmd->argl[i], &ignore)) {
            dict_set(o->set, c->cmd->argv[i], c->cmd->argl[i], (dictval){ .p = nullptr });
            added++;
        }
    }
    if (added) { (*c->dirty)++; c->is_write = true; }
    reply_int(OUT(c), added);
}
```

Send a member twice in one call and it counts once, because the dict already holds it the second
time. The `dirty` count and `is_write` flag feed persistence, which later lessons build. `SCARD`
is the dict's length, `SISMEMBER` is one lookup, and `SMEMBERS` iterates the keys. With the task
below finished and the server running on port 7705:

```console
$ redis-cli -p 7705 sadd tags redis c systems redis
(integer) 3
$ redis-cli -p 7705 scard tags
(integer) 3
$ redis-cli -p 7705 sismember tags c
(integer) 1
$ redis-cli -p 7705 sismember tags java
(integer) 0
$ redis-cli -p 7705 srem tags systems
(integer) 1
$ redis-cli -p 7705 smembers tags
1) "c"
2) "redis"
```

`redis` was given twice but added once, so `SCARD` is 3, not 4. The members come back in no
particular order, which is correct. A set is unordered, and the dict iterates in slot order, not
insertion order, so `c` comes out before `redis` although it went in after. A client that needs an order sorts the result itself, or reaches for the sorted
set in the next lesson.

## Membership is the whole point

The reason a set is a hash and not a list is the membership test. `SISMEMBER` on a list would walk
every element, and on a hash it is a single lookup regardless of size. That is the same reasoning
as the last lesson, applied again. The structure is chosen so the defining operation is fast. A set's
defining operation is "present?", so it is a hash.

```quiz
id: set-no-value
question: "Why does a set store each member as a dict key with a `nullptr` value, rather than as a value in a list?"
options:
  - text: "A dict key is unique and looked up in constant time, so membership and no-duplicates come for free, while a list would need a linear scan to check either."
    correct: true
    why: "The set's defining operation is membership, which a hash answers in O(1) while enforcing uniqueness. A list answers it in O(n)."
  - text: "A dict uses less memory than a list for the same members."
    why: "A dict typically uses more memory per element. It is chosen for the O(1) membership and uniqueness, not for size."
  - text: "Lists cannot hold strings as elements."
    why: "Lists hold arbitrary byte strings. The reason for a hash is the cost of the membership test, not what a list can store."
  - text: "The `nullptr` value saves the cost of allocating the member."
    why: "The member is still copied into the dict key. The empty value slot is there because a set has no values."
explain: "A set is defined by membership and uniqueness. A dict key gives both in constant time, because lookups are O(1) and keys cannot repeat. The value slot is empty because a set has no values."
```

```quiz
id: set-sadd-count
question: "A fresh key gets `SADD colors red green red blue green`. What does it return, and what is `SCARD` afterwards?"
options:
  - text: "SADD returns 3 and SCARD is 3, because red, green and blue are added once each and the repeats count zero."
    correct: true
    why: "SADD returns the members it added, and a set holds no duplicates, so the three distinct colours are added once."
  - text: "SADD returns 5 and SCARD is 5, one per argument."
    why: "The two repeats are not new members. Both the return and the cardinality count distinct members, which is 3."
  - text: "SADD returns 5 and SCARD is 3."
    why: "SADD returns the number added, not the number of arguments, so it matches the 3 distinct members, not 5."
  - text: "SADD returns 3 and SCARD is 5."
    why: "SCARD is the number of distinct members, 3, and a set never stores the repeats."
explain: "SADD returns how many members were newly added, and a set stores no duplicates. Of the five arguments, three are distinct, so SADD returns 3 and SCARD is 3."
```

```task
id: build-sets
title: Implement the set commands
goal: |
  In `~/lab/project-server/server`, the set object type, a `dict` of members, exists but its
  commands in `commands.c` are stubs. Implement them:

  - `SADD`, which inserts each member that is not already present and returns the count added
  - `SREM`, which removes members, returns the count removed, and deletes the key when the set is
    empty
  - `SISMEMBER` and `SCARD`
  - `SMEMBERS`, which writes every member as an array

  Store each member as a dict key with a `nullptr` value. The set owns only its keys, so its
  object is freed with `dict_free(o->set, nullptr)`.
hints:
  - "Check `dict_get` before `dict_set` in SADD so a repeat does not inflate the count."
  - "SREM that empties the set should `db_delete` the key, because there are no empty sets."
  - "The value slot is always `nullptr`, because a set has no values to own or free."
folder: /home/learner/lab/project-server/server
setup: |
  @include shared/sets.sh
  prepare_sets
checks:
  - name: the server builds clean
    run: cy-build /home/learner/lab/project-server/server
    expect: ok
  - name: the set commands behave
    run: |
      D=/home/learner/lab/project-server/server
      cy-build "$D" >/dev/null 2>&1
      "$D/prog" 7705 >/dev/null 2>&1 &
      p=$!
      i=0; while [ $i -lt 30 ]; do redis-cli -p 7705 ping 2>/dev/null | grep -q PONG && break; i=$((i+1)); sleep 0.1; done
      redis-cli -p 7705 sadd tags redis c systems redis
      redis-cli -p 7705 scard tags
      redis-cli -p 7705 sismember tags c
      redis-cli -p 7705 sismember tags java
      redis-cli -p 7705 srem tags systems
      redis-cli -p 7705 smembers tags | sort
      kill $p 2>/dev/null
    expect: |
      3
      3
      1
      0
      1
      c
      redis
  - name: a set stores no values, so freeing it leaks nothing
    run: |
      cy-test /home/learner/lab/project-server/server <<'T'
      #include <cy/assert.h>
      #include "server.h"
      #include <string.h>
      CY_TEST(sadd_stores_no_values) {
          db *d = db_new();
          client cl = {0};
          long long dirty = 0;
          const char *f = "*4\r\n$4\r\nSADD\r\n$4\r\ntags\r\n$5\r\nredis\r\n$1\r\nc\r\n";
          command cmd;
          resp_parse(f, strlen(f), &cmd);
          client_ctx ctx = { .cmd = &cmd, .self = &cl, .d = d, .dirty = &dirty };
          command_dispatch(&ctx);
          command_free(&cmd);
          CY_ASSERT_EQ(cl.out.len, (size_t)4);
          CY_ASSERT(memcmp(cl.out.data, ":2\r\n", 4) == 0);
          buf_free(&cl.out);
          db_free(d);                  /* frees the set with dict_free(o->set, nullptr) */
      }
      T
    expect: ok
solution: |
  @include shared/sets.sh
  solve_sets
  cd /home/learner/lab/project-server/server && cy-build .
```

````mistakes
A set stores only members, never values. Treat it like a hash and `strdup` a value into the dict,
writing `(dictval){ .p = strdup("1") }` in `cmd_sadd`, and that copy is never freed, because a set
is torn down with `dict_free(o->set, nullptr)`, with no value destructor. The task's third check
runs this test, which adds two members and frees the whole db:

```console
$ cy-test . <<'T'
#include <cy/assert.h>
#include "server.h"
#include <string.h>
CY_TEST(sadd_stores_no_values) {
    db *d = db_new();
    client cl = {0};
    long long dirty = 0;
    const char *f = "*4\r\n$4\r\nSADD\r\n$4\r\ntags\r\n$5\r\nredis\r\n$1\r\nc\r\n";
    command cmd;
    resp_parse(f, strlen(f), &cmd);
    client_ctx ctx = { .cmd = &cmd, .self = &cl, .d = d, .dirty = &dirty };
    command_dispatch(&ctx);
    command_free(&cmd);
    CY_ASSERT_EQ(cl.out.len, (size_t)4);
    CY_ASSERT(memcmp(cl.out.data, ":2\r\n", 4) == 0);
    buf_free(&cl.out);
    db_free(d);                  /* frees the set with dict_free(o->set, nullptr) */
}
T
==89223==ERROR: LeakSanitizer: detected memory leaks
SUMMARY: AddressSanitizer: 4 byte(s) leaked in 2 allocation(s).
```

That is two copies of `"1"`, each two bytes with its NUL, one for each member. With the value
slot left `nullptr` the same test prints `ok`. The member itself is the dict's key, which the dict
already owns and frees. The value slot must stay `nullptr`. Keeping the ownership model straight, one owner per allocation, is what lets a
container type pass under the sanitizers without a single explicit leak check.
````
