---
id: deleting-entries
title: Deleting entries
summary: "XDEL removes entries by ID from anywhere in a stream: for a GDPR erasure, a bad event, or a processed job. See what it does inside a node, why the memory is not always freed at once, and why a deleted entry can leave a dangling reference in a consumer group's pending list."
minutes: 20
objectives:
  - Remove entries by ID with `XDEL`, and read its reply
  - Say how deletion inside a listpack node works and when memory comes back
  - Explain the dangling references XDEL leaves in a group's PEL
  - Read `max-deleted-entry-id`
sources:
  - title: "XDEL"
    url: https://redis.io/docs/latest/commands/xdel/
---

## XDEL

`XDEL key id [id ...]` removes entries and returns how many it removed:

```console runnable
$ for i in 1 2 3 4 5; do redis-cli XADD audit $i-0 user u$i > /dev/null; done

$ redis-cli XDEL audit 2-0 4-0 99-0
(integer) 2

$ redis-cli XLEN audit
(integer) 3

$ redis-cli XINFO STREAM audit | grep -A1 -x max-deleted-entry-id
max-deleted-entry-id
4-0
```

Two entries went; 99-0 did not exist. `max-deleted-entry-id` records the highest ID ever deleted, which consumer groups use to compute their lag.

## Inside a node

An entry in the middle of a listpack node is not cut out: it is **flagged as deleted**, and readers skip it. The node's memory is reclaimed only when every entry in it is deleted, at which point the whole node is freed. So deleting scattered entries frees little memory; trimming the oldest nodes frees a lot. `XDEL` suits occasional removals, not routine retention.

## Dangling references

`XDEL` does not touch consumer groups. If a deleted entry was pending in a group, its ID stays in the PEL with nothing behind it:

```console runnable
$ redis-cli XGROUP CREATE audit g 0
OK

$ redis-cli XREADGROUP GROUP g c COUNT 10 STREAMS audit '>' | grep -cE '^[0-9]+-'
3

$ redis-cli XDEL audit 5-0
(integer) 1

$ redis-cli XPENDING audit g - + 10 | grep -E '^[0-9]+-'
1-0
3-0
5-0

$ redis-cli XAUTOCLAIM audit g c 0 0-0 JUSTID
1) "0-0"
2) 1) "1-0"
   2) "3-0"
3) 1) "5-0"
```

`5-0` is still pending after its entry was deleted. `XAUTOCLAIM` reports it in the third part of its reply, the deleted IDs, and removes it from the PEL. Redis 8.2 added deletion policies that handle this at deletion time, the next lesson.

```mistakes
- **Using XDEL for retention.** Scattered deletions free little memory; trim instead.
- **Deleting entries that groups still hold.** Their IDs dangle in the PEL; use XDELEX with DELREF, or clean up with XAUTOCLAIM.
- **Expecting XDEL to shrink memory at once.** A node is freed only when all its entries are gone.
```

## Practice

```quiz
id: del-memory
question: Why does deleting every other entry of a stream free little memory?
options:
  - XDEL does nothing
  - text: Entries are flagged in their node, and a node is freed only when all its entries are deleted
    correct: true
  - Memory is freed on restart
  - Streams never free memory
explain: Trimming whole nodes is what frees memory.
```

```task
id: del-erase
title: Erase a user's events
goal: |
  The stream `activity` holds events with a `user` field. Delete every entry whose `user` is `u7`.
setup: |
  redis-cli DEL activity >/dev/null
  redis-cli XADD activity 1-0 user u3 a x >/dev/null
  redis-cli XADD activity 2-0 user u7 a y >/dev/null
  redis-cli XADD activity 3-0 user u5 a z >/dev/null
  redis-cli XADD activity 4-0 user u7 a w >/dev/null
hints:
  - "Find the IDs: `redis-cli --raw XRANGE activity - +` prints each ID, then its fields."
  - '`XDEL activity 2-0 4-0`'
checks:
  - name: no entry for u7 is left
    run: redis-cli --raw XRANGE activity - + | grep -c '^u7$'
    expect: "0"
  - name: two entries remain
    run: redis-cli --raw XLEN activity
    expect: "2"
solution: |
  redis-cli XDEL activity 2-0 4-0
```
