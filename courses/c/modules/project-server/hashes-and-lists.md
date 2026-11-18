---
id: hashes-and-lists
title: "Hashes and lists"
summary: "Add two container types on the right internal structures: a doubly linked list for push and pop at both ends, and a hash for fields within a key."
minutes: 24
objectives:
  - "Implement LPUSH, RPUSH, LPOP, RPOP, LLEN and LRANGE on a doubly linked list"
  - "Implement HSET, HGET, HDEL, HLEN and HGETALL on a per-key hash"
  - "Return WRONGTYPE when a command meets a key holding another type"
sources:
  - title: "Redis lists"
    url: https://redis.io/docs/latest/develop/data-types/lists/
  - title: "Redis hashes"
    url: https://redis.io/docs/latest/develop/data-types/hashes/
  - title: "cppreference: struct and flexible array members"
    url: https://en.cppreference.com/w/c/language/struct
resources:
  - title: "Redis LRANGE command"
    url: https://redis.io/docs/latest/commands/lrange/
    kind: reference
    note: "The negative-index and inclusive-range rules you reproduce here."
---

A Redis key holds more than a string. This lesson adds two container types, and the point is that
each wants a different internal structure. A **list** is pushed and popped at both ends, so it is a
doubly linked list: constant time at head and tail, no shifting. A **hash** is a set of fields
within one key, so it is a small hash table of its own, the same `dict` the keyspace uses. Choosing
the structure to fit the operations is the whole job; the commands fall out of it.

## A list is a deque

`LPUSH` and `RPUSH` add at the head and tail; `LPOP` and `RPOP` remove from them. A doubly linked
list does all four in constant time because each node knows its neighbours. The list object holds a
head, a tail, and a length, and each item is a node with the value stored inline after it:

```c
typedef struct litem {
    struct litem *prev, *next;
    size_t len;
    char   buf[];   /* the value bytes, then a NUL, in the same allocation as the node */
} litem;
```

The `buf[]` is a **flexible array member**: one allocation holds the node and its bytes together,
so a push is a single `malloc` and a pop is a single `free`. `LRANGE` walks from the head counting
indices, honouring Redis's rules: negative indices count from the end, and the range is inclusive,
so `0 -1` means the whole list.

```console
$ redis-cli -p 7704 rpush timeline post1 post2 post3
3
$ redis-cli -p 7704 lpush timeline post0
4
$ redis-cli -p 7704 lrange timeline 0 -1
post0
post1
post2
post3
$ redis-cli -p 7704 lpop timeline
post0
$ redis-cli -p 7704 rpop timeline
post3
```

`RPUSH` returned the new length each time, `LPUSH post0` put it at the front, and the two pops took
from opposite ends. When the last element is popped the key disappears, the way an empty list does
in Redis: a key is its contents, and there are no empty containers.

## A hash is a dict inside a key

`HSET user:1 name alice age 30` stores fields within one key. That is exactly a hash table, so the
object holds a `dict` mapping each field to its value, and the commands are thin wrappers over
`dict_set`, `dict_get` and `dict_del`. `HSET` returns the number of *new* fields; updating an
existing field counts zero. `HGETALL` iterates the dict and writes field and value alternately:

```console
$ redis-cli -p 7704 hset user:1 name alice age 30 city paris
3
$ redis-cli -p 7704 hget user:1 name
alice
$ redis-cli -p 7704 hdel user:1 city
1
$ redis-cli -p 7704 hlen user:1
2
```

The field values are owned by the hash: each is a `malloc`'d copy, freed when the field is
overwritten or deleted, and the whole dict is freed when the key goes. That ownership is why the
unit tests run under the sanitizers: a container type that forgets to free an overwritten value
leaks, and the leak is caught.

## One keyspace, many types

A key holds exactly one type, and a command built for one type must refuse a key holding another.
That is what `typed(c, OBJ_LIST)` enforces: it looks up the key, and if the object is there but is
not a list, it answers `WRONGTYPE` and the command stops. Ask for a list key with `GET`, and you
get the same guard from the other side:

```console
$ redis-cli -p 7704 get timeline
WRONGTYPE Operation against a key holding the wrong kind of value
```

```quiz
id: list-structure
question: "Why is a Redis list backed by a doubly linked list rather than a growable array like the keyspace's values?"
options:
  - text: "LPUSH, RPUSH, LPOP and RPOP all act at the ends, and a doubly linked list does head and tail operations in constant time with no shifting."
    correct: true
    why: "The operations are push/pop at both ends, which a deque handles in O(1); an array would shift every element on a left push."
  - text: "A linked list uses less memory than an array for the same elements."
    why: "A linked list usually uses more memory (two pointers per node); it is chosen for the O(1) end operations, not for size."
  - text: "A linked list keeps the elements sorted automatically."
    why: "A list preserves insertion order, not sorted order, and a linked list sorts nothing on its own."
  - text: "Arrays cannot store variable-length values."
    why: "Arrays can store pointers to variable-length values; the reason is the cost of inserting at the front, which an array pays and a deque does not."
explain: "A list's operations are at its two ends. A doubly linked list makes LPUSH/RPUSH/LPOP/RPOP O(1); a left push on an array would shift every element. Fit the structure to the operations."
```

```quiz
id: hash-hset-return
question: "A client runs `HSET user:1 name alice age 30` and then `HSET user:1 age 31 city paris`. What does the second HSET return?"
options:
  - text: "1, because only `city` is a new field; updating `age` counts zero."
    correct: true
    why: "HSET returns the count of fields that did not already exist; `age` was present, `city` was not."
  - text: "2, because it set two fields."
    why: "It set two fields but only one, `city`, is new; the return is the count of newly created fields."
  - text: "0, because the key already existed."
    why: "The return counts new fields, not new keys; `city` is a new field so the answer is at least one."
  - text: "4, the total number of fields now in the hash."
    why: "HSET returns how many fields it added this call, not the hash's size; that is HLEN."
explain: "HSET returns the number of fields that were created, not updated. `age` already existed so it does not count; only `city` is new, so the answer is 1."
```

```task
id: build-lists-hashes
title: Implement the list and hash commands
goal: |
  In `~/lab/project-server/server`, the list and hash object types exist (a `list` with `litem`
  nodes, a `dict` for hashes) but their commands in `commands.c` are stubs. Implement them:

  - lists: `LPUSH`, `RPUSH` (return the new length), `LPOP`, `RPOP`, `LLEN`, and `LRANGE` with
    negative indices and an inclusive range; delete the key when the list becomes empty;
  - hashes: `HSET` (return the count of new fields), `HGET`, `HDEL`, `HLEN`, `HGETALL`.

  Guard every command with `typed(c, OBJ_LIST)` or `typed(c, OBJ_HASH)` so a wrong-typed key
  answers `WRONGTYPE`. Hash field values are owned copies; free them on overwrite and delete.
hints:
  - "`list_push_head` / `list_push_tail` and `list_pop_head` / `list_pop_tail` are written; call them."
  - "For `LRANGE`, add the length to a negative index, clamp to the ends, and the range is inclusive."
  - "`HSET` overwriting a field must `free` the old value before storing the new one, or it leaks."
folder: /home/learner/lab/project-server/server
setup: |
  @include shared/hashes-and-lists.sh
  prepare_hashes_and_lists
checks:
  - name: the server builds clean
    run: cy-build /home/learner/lab/project-server/server
    expect: ok
  - name: lists and hashes behave
    run: |
      D=/home/learner/lab/project-server/server
      cy-build "$D" >/dev/null 2>&1
      "$D/prog" 7704 >/dev/null 2>&1 &
      p=$!
      i=0; while [ $i -lt 30 ]; do redis-cli -p 7704 ping 2>/dev/null | grep -q PONG && break; i=$((i+1)); sleep 0.1; done
      redis-cli -p 7704 rpush timeline post1 post2 post3
      redis-cli -p 7704 lpush timeline post0
      redis-cli -p 7704 lrange timeline 0 -1
      redis-cli -p 7704 lpop timeline
      redis-cli -p 7704 rpop timeline
      redis-cli -p 7704 hset user:1 name alice age 30 city paris
      redis-cli -p 7704 hget user:1 name
      redis-cli -p 7704 hdel user:1 city
      redis-cli -p 7704 hlen user:1
      redis-cli -p 7704 get timeline
      kill $p 2>/dev/null
    expect: |
      3
      4
      post0
      post1
      post2
      post3
      post0
      post3
      3
      alice
      1
      2
      WRONGTYPE Operation against a key holding the wrong kind of value
  - name: the hash owns and frees its values, no leaks
    run: |
      cy-test /home/learner/lab/project-server/server <<'T'
      #include <cy/assert.h>
      #include "server.h"
      #include <string.h>
      CY_TEST(hash_owns_values) {
          robj *o = obj_hash();
          char *v1 = strdup("first");
          dict_set(o->h, "f", 1, (dictval){ .p = v1 });
          dictval got;
          CY_ASSERT(dict_get(o->h, "f", 1, &got));
          CY_ASSERT_STR((char *)got.p, "first");
          obj_free(o);                 /* must free the value, under ASan+valgrind */
      }
      T
    expect: ok
solution: |
  @include shared/hashes-and-lists.sh
  solve_hashes_and_lists
  cd /home/learner/lab/project-server/server && cy-build .
```

````mistakes
A key holds one type, and a command must say so when it meets the wrong one. Forget the
`typed` guard, and `GET` on a list would read `o->str.buf` of an object whose active union member
is a `list *`: a pointer read as a byte buffer, undefined behaviour and very likely a crash. The
guard turns that into a clean protocol error instead:

```console
$ redis-cli -p 7704 get timeline
WRONGTYPE Operation against a key holding the wrong kind of value
```

`timeline` is a list, and `GET` is for strings, so the server refuses rather than reinterpreting
the bytes. Every typed command starts with `typed(c, OBJ_...)` for the same reason: the union in
`robj` is only safe to read through the member its `type` names.
````
