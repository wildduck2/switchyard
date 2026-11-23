---
id: snapshot
title: "Persistence by snapshot"
summary: "Save the whole dataset to a file and load it on startup, and do the save without pausing the server by forking a child that writes while the parent keeps serving."
minutes: 24
objectives:
  - "Serialise every key, its type, value and TTL to a file, and read it back"
  - "Swap the file in atomically with rename so a crash never leaves a half-written dump"
  - "Fork a child that writes the snapshot while the parent keeps answering clients"
sources:
  - title: "Redis persistence"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/persistence/
  - title: "fork(2)"
    url: https://man7.org/linux/man-pages/man2/fork.2.html
  - title: "rename(2)"
    url: https://man7.org/linux/man-pages/man2/rename.2.html
resources:
  - title: "_exit(2)"
    url: https://man7.org/linux/man-pages/man2/_exit.2.html
    kind: reference
    note: "Why a forked child ends with _exit, not exit, so it runs none of the parent's cleanup."
---

The server holds everything in memory, so a restart loses it all. This lesson adds *snapshot
persistence*, writing the whole dataset to a file and loading it back on startup. The naive way
would freeze the server for the length of the write, which for a large dataset is seconds of
downtime. Redis avoids that with a trick that only a systems language gives you cleanly. It
forks. The child gets a frozen copy of memory and writes it to disk while the parent keeps
serving. This is `fork` from [[processes]], doing real work.

## A file format for the dataset

A snapshot is every key with enough to rebuild it, the key bytes, whether it has a TTL and when,
its type, and the type's contents. The format here is small and binary. It is a magic number, a
key count, then per key a sized key, an expire time if any, a type byte, and the payload. A string
is its bytes, a list is a count then each element, a hash is a count then each field and value, a
set is a count then each member, and a sorted set is a count then each member and score. The
outline of `db_save_snapshot` in the finished `db.c`, with the per-key loop cut:

```c
bool db_save_snapshot(db *d, const char *path) {
    char tmp[1024];
    snprintf(tmp, sizeof tmp, "%s.tmp", path);
    FILE *f = fopen(tmp, "wb");
    ...                                    /* magic, key count, each key and its object */
    fflush(f);
    if (fclose(f) != 0) return false;
    return rename(tmp, path) == 0;         /* atomic swap */
}
```

The write goes to a temporary file and then `rename`s over the real one. `rename` within a
filesystem is *atomic*, so the dump file is either the complete old snapshot or the complete new
one, never a half-written mixture. If the process dies mid-write, the real file is untouched and
the `.tmp` is garbage you ignore. Writing in place instead would, on a crash, leave a corrupt dump
that fails to load, losing the very data you were trying to protect. Loading reverses the format,
rebuilding each object and setting any TTL, and the server starts with the dataset intact.

## BGSAVE forks

`SAVE` writes the snapshot in the foreground, blocking the loop until it finishes. `BGSAVE` does it
without the pause, and the mechanism is `fork`. The heart of `cmd_bgsave` in the finished
`commands.c`, where `path` is the file given with `--rdb`:

```c
pid_t pid = fork();
if (pid < 0) { reply_error(OUT(c), "ERR fork failed"); return; }
if (pid == 0) {
    /* the child: a frozen copy of the dataset at the moment of the fork */
    _exit(db_save_snapshot(c->d, path) ? 0 : 1);
}
reply_simple(OUT(c), "Background saving started");
```

After `fork`, there are two processes with identical memory. The child writes the snapshot it sees,
a consistent picture frozen at the fork, and the parent returns to the event loop immediately.
Copy-on-write in the kernel means the two share physical pages until one writes, so the child's
snapshot costs almost no extra memory unless the parent changes a lot of keys while it runs. The
child ends with `_exit`, not `exit`, so it runs none of the parent's cleanup, flushes none of the
parent's buffers, and ends as soon as its file is written.

With the task below finished, start the server with a dump file, store two keys, and save in the
background:

```console
$ ./prog 7708 --rdb dump.crd &
[1] 93640
listening on 127.0.0.1:7708
$ redis-cli -p 7708 set site switchyard
OK
$ redis-cli -p 7708 rpush queue a b c
(integer) 3
$ redis-cli -p 7708 bgsave
Background saving started
$ redis-cli -p 7708 ping
PONG
$ kill %1
[1]  + 93640 terminated  ./prog 7708 --rdb dump.crd
```

`BGSAVE` answered at once, and the parent went straight back to serving, which is why `PING`
gets its `PONG`. Two keys take the child no time at all, but the parent would answer the same way
if the dump took seconds. Start the server again on the same file, and the data is there:

```console
$ ./prog 7708 --rdb dump.crd &
[1] 93803
listening on 127.0.0.1:7708
$ redis-cli -p 7708 get site
"switchyard"
$ redis-cli -p 7708 lrange queue 0 -1
1) "a"
2) "b"
3) "c"
$ kill %1
[1]  + 93803 terminated  ./prog 7708 --rdb dump.crd
```

```quiz
id: snapshot-fork-cow
question: "BGSAVE forks a child to write the snapshot. Why does the child write a consistent picture of the dataset even though the parent keeps modifying keys?"
options:
  - text: "The child has its own copy of the address space as of the fork, and copy-on-write means the parent's later changes touch new pages the child never sees."
    correct: true
    why: "fork duplicates the address space logically. The child's view is frozen at the fork, and COW makes that cheap by sharing unchanged pages."
  - text: "The parent stops modifying keys until the child finishes."
    why: "The parent keeps serving writes. The child's consistency comes from having its own frozen copy, not from the parent pausing."
  - text: "The child and parent share memory, so they always see the same data."
    why: "They share physical pages only until one writes. A parent write copies the page, so the child keeps the old value."
  - text: "The child reads the keys back from the socket."
    why: "The child reads memory it inherited from the fork, not the network, so the snapshot is of in-memory state."
explain: "fork gives the child a logical copy of memory frozen at the call. Copy-on-write shares unchanged pages and copies a page only when the parent writes it, so the child serialises a consistent snapshot cheaply while the parent serves on."
```

```quiz
id: snapshot-atomic-rename
question: "Why does the snapshot write to a temporary file and then `rename` it over the target, instead of writing the target directly?"
options:
  - text: "rename within a filesystem is atomic, so a crash leaves either the complete old snapshot or the complete new one, never a half-written file."
    correct: true
    why: "Writing in place could be interrupted mid-write, leaving a corrupt dump, and the temp-then-rename keeps a valid file at all times."
  - text: "Writing to a temporary file is faster than writing to the final name."
    why: "The write speed is the same. The temp file exists for atomicity, not performance."
  - text: "rename compresses the file as it moves it."
    why: "rename only changes the name and does not transform the contents. The point is atomicity."
  - text: "The target file cannot be opened for writing while the server runs."
    why: "It can be opened. The temp-then-rename pattern is about never leaving a partially written dump, not file locking."
explain: "A direct write that is interrupted leaves a corrupt dump, losing the data it was meant to protect. Writing to a temp file and renaming it over the target is atomic, so readers always see a complete snapshot, old or new."
```

```task
id: build-snapshot
title: Implement snapshot save and load
goal: |
  In `~/lab/project-server/server`, `db_save_snapshot` and `db_load_snapshot` in `db.c` are stubs
  returning false, and `SAVE` and `BGSAVE` in `commands.c` are stubs. Implement them:

  - `db_save_snapshot`, which writes a magic number, the key count, and for each key its bytes, its
    TTL if any, a type byte and the payload, to a temp file, then `rename`s it over the target
  - `db_load_snapshot`, which reads it back, rebuilding each object and its TTL
  - `SAVE`, which writes synchronously, and `BGSAVE`, which forks and has the child `_exit` after
    writing

  Every type must survive, strings, lists, hashes, sets and sorted sets. The server is started with
  `--rdb FILE`, which loads the file on startup and is where `SAVE` writes. The checks save,
  restart, and confirm every type and a TTL survived, then load a saved hash under the sanitizers
  and free it.
hints:
  - "Write to `FILE.tmp` and `rename` it over `FILE` so a crash never leaves a half file."
  - "In the BGSAVE child, call `_exit`, not `exit`, so none of the parent's cleanup runs."
  - "Load must set the TTL after the object, with `db_set_expire`, for keys that had one."
folder: /home/learner/lab/project-server/server
setup: |
  @include shared/snapshot.sh
  prepare_snapshot
checks:
  - name: the server builds clean
    run: cy-build /home/learner/lab/project-server/server
    expect: ok
  - name: data saved then reloaded survives a restart
    run: |
      D=/home/learner/lab/project-server/server
      cy-build "$D" >/dev/null 2>&1
      rm -f /tmp/snap8.crd
      "$D/prog" 7708 --rdb /tmp/snap8.crd >/dev/null 2>&1 &
      p=$!
      i=0; while [ $i -lt 30 ]; do redis-cli -p 7708 ping 2>/dev/null | grep -q PONG && break; i=$((i+1)); sleep 0.1; done
      redis-cli -p 7708 set site switchyard >/dev/null
      redis-cli -p 7708 rpush queue a b c >/dev/null
      redis-cli -p 7708 zadd board 10 x 20 y >/dev/null
      redis-cli -p 7708 hset user:1 name alice >/dev/null
      redis-cli -p 7708 sadd tags c >/dev/null
      redis-cli -p 7708 set token xyz EX 100 >/dev/null
      redis-cli -p 7708 bgsave >/dev/null
      j=0; while [ $j -lt 30 ]; do [ -f /tmp/snap8.crd ] && break; j=$((j+1)); sleep 0.1; done
      kill $p 2>/dev/null; wait 2>/dev/null
      "$D/prog" 7708 --rdb /tmp/snap8.crd >/dev/null 2>&1 &
      p=$!
      i=0; while [ $i -lt 30 ]; do redis-cli -p 7708 ping 2>/dev/null | grep -q PONG && break; i=$((i+1)); sleep 0.1; done
      redis-cli -p 7708 get site
      redis-cli -p 7708 lrange queue 0 -1
      redis-cli -p 7708 zrange board 0 -1 WITHSCORES
      redis-cli -p 7708 hget user:1 name
      redis-cli -p 7708 smembers tags
      t=$(redis-cli -p 7708 ttl token); [ "$t" -gt 90 ] && [ "$t" -le 100 ] && echo "token keeps its ttl"
      redis-cli -p 7708 dbsize
      kill $p 2>/dev/null
      rm -f /tmp/snap8.crd
    expect: |
      switchyard
      a
      b
      c
      x
      10
      y
      20
      alice
      c
      token keeps its ttl
      6
  - name: a reloaded hash has one owner and frees cleanly
    run: |
      cy-test /home/learner/lab/project-server/server <<'T'
      #include <cy/assert.h>
      #include "server.h"
      #include <stdio.h>
      #include <string.h>
      CY_TEST(a_reloaded_hash_frees_cleanly) {
          const char *path = "/tmp/cy-snapshot-test.crd";
          db *d = db_new();
          robj *h = obj_hash();
          dict_set(h->h, "name", 4, (dictval){ .p = strdup("alice") });
          db_set_obj(d, "user:1", 6, h);
          CY_ASSERT(db_save_snapshot(d, path));
          db_free(d);
          db *e = db_new();
          CY_ASSERT(db_load_snapshot(e, path));
          robj *o = db_lookup(e, "user:1", 6);
          CY_ASSERT(o && o->type == OBJ_HASH);
          dictval v;
          CY_ASSERT(dict_get(o->h, "name", 4, &v));
          CY_ASSERT_STR((char *)v.p, "alice");
          db_free(e);
          remove(path);
      }
      T
    expect: ok
solution: |
  @include shared/snapshot.sh
  solve_snapshot
  cd /home/learner/lab/project-server/server && cy-build .
```

````mistakes
Serialisation is where ownership bugs surface, because load builds objects that teardown later
frees. Free a hash value right after handing it to the dict on load, with a `free(val);` after the
`dict_set` in the hash case of the loader, and you have handed one allocation to two owners, the
dict and your `free`. The task's last check saves a hash, loads it into a fresh db, and reads the
field back:

```console
==93209==ERROR: AddressSanitizer: heap-use-after-free on address 0xfc1f8e3e00f0 at pc 0xffff8fd907a4 bp 0xfffff34d4960 sp 0xfffff34d4140
SUMMARY: AddressSanitizer: heap-use-after-free /var/cache/cy-grade/7ae95e00fbd6a31f/cy_grade_test.c:19 in a_reloaded_hash_frees_cleanly
```

Line 19 of the test is the `CY_ASSERT_STR` that reads the value, so the sanitizer stops at the
first use of the freed block, before teardown frees it a second time. The plain server shows why
that matters. In the restart check, `HGET user:1 name` answered `user:1` instead of `alice`,
because the freed block had already been handed out again and held other bytes. Once `dict_set`
takes the value, the dict owns it and will free it, and your code must not. The rule is the same
one from [[project-containers]], carried onto disk, one allocation, one owner. Load reads
bytes into fresh allocations and hands each to exactly one structure, which frees it in turn.
````
