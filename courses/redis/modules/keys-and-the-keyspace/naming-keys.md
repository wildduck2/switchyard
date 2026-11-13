---
id: naming-keys
title: Naming keys
summary: "Key names are the only schema Redis has. Choose a naming scheme with object types, IDs and colons, keep names short but readable, and see how a good scheme makes scans, ACL patterns, cluster hash tags and search prefixes work for you."
minutes: 25
objectives:
  - Design key names in the form `type:id:field` and say what each part is for
  - Weigh short names against readable ones, with the memory each costs
  - Say how names drive `SCAN` patterns, ACL key patterns, search index prefixes and cluster hash tags
  - Avoid names that collide, change meaning or hold user input unescaped
sources:
  - title: "Keys and values"
    url: https://redis.io/docs/latest/develop/using-commands/keyspace/
---

## The only schema

Redis has no tables, so the name of a key is where its meaning lives. The docs' [keyspace page](https://redis.io/docs/latest/develop/using-commands/keyspace/) gives the rules of thumb, and the lab data follows them:

```console runnable
$ redis-cli --scan --count 1000 | cut -d: -f1 | sort | uniq -c
    500 catalog
   2000 doc
      1 geo
      1 leaderboard
    500 product
      1 stream
      4 ts
    200 user
```

Every key starts with its kind: `user`, `product`, `catalog`, `doc`, `leaderboard`, `geo`, `ts` and `stream`. The colon separates the parts, and the convention is so common that tools such as Redis Insight draw keys as a tree split at the colons.

## A scheme: type, id, detail

The usual shape is **object type**, **id**, and optionally a **detail**:

- `user:42` is user 42's hash.
- `user:42:sessions` is a set of that user's session IDs.
- `session:9f3c...` is one session.
- `leaderboard:2026-11` is November's board, and `leaderboard:global` the all-time one.
- `cache:/products?page=2` caches a URL.

Read in the other direction, a name answers "what is this, whose is it, and which part of it". A newcomer to the codebase can guess what `order:1007:items` holds without reading a line of code.

## Short, but not cryptic

A key name is stored once per key, so its length costs memory. Measure it:

```console runnable
$ redis-cli SET u:1:n Ada
OK

$ redis-cli SET user:1:display-name Ada
OK

$ redis-cli MEMORY USAGE u:1:n
(integer) 32

$ redis-cli MEMORY USAGE user:1:display-name
(integer) 48
```

The longer name costs 16 bytes more for this key, 48 against 32: over a hundred million keys that adds up, and for ten thousand it does not matter. The docs' advice is to prefer readable names and shorten only when you have measured. `u:1:n` saves bytes and costs every reader a guess.

Very long names cost twice: once in memory, and once in every lookup, which compares the whole name. Hash a long natural key, such as a URL with a long query string, to a fixed length:

```console runnable
$ printf '%s' '/products?category=bikes&sort=price&page=2&lang=en' | sha1sum | cut -c1-16
117e8466812395a5
```

`cache:url:` followed by those 16 hex characters is a short, fixed-length key for that URL.

## Names do work for you

A consistent scheme pays off in four places later in the course:

- **Scans**: `redis-cli --scan --pattern 'session:*'` finds every session, and nothing else.
- **ACLs**: a user can be allowed `~cache:*` and nothing more, which the security module sets up.
- **Search indexes**: `FT.CREATE ... PREFIX 1 product:` indexes every hash whose name starts with `product:`, and new products are indexed as they are written.
- **Cluster hash tags**: in `{user:42}:cart` and `{user:42}:orders`, only the part in braces decides which node holds the key, so a user's keys stay together and can be used in one transaction. The cluster part covers it.

## Names to avoid

- **Names that change meaning.** `user:42:active` holding `yes` today and a timestamp tomorrow breaks every reader. Rename the key when the meaning changes.
- **Raw user input in a name.** A user name containing `:` or `*` can make `user:{name}` collide with another key or match a pattern you did not intend. Use an ID, or hash the input.
- **One huge key.** `all-users` holding every user in one hash is a big key: slow to delete, impossible to spread over a cluster. One key per object.
- **Names that differ only by case or spacing.** `User:1` and `user:1` are two keys, and nobody will notice which one a bug wrote.

```mistakes
- **Treating `:` as structure.** It is a convention; Redis sees one string, and `SCAN` with `user:*` also matches `user:42:sessions`.
- **Shortening names before measuring.** A few bytes per key matter only at hundreds of millions of keys.
- **Putting user input straight into names.** Use IDs or hashes, so input cannot collide with other keys or patterns.
- **Storing everything in one key.** Big keys are slow to delete and to move. One key per object.
```

## Practice

```quiz
id: name-pattern-overlap
question: SCAN with the pattern user:* returns user:42 and also user:42:sessions. Why?
options:
  - SCAN ignores the colon
  - text: '* matches any characters, colons included, because the colon is only part of the name'
    correct: true
  - user:42:sessions is a field of user:42
  - It is a bug in SCAN
explain: To match only users, use user:? patterns that fit your ID format, or keep sessions under a different prefix.
```

```quiz
id: name-long-url
question: You cache pages by URL, and some URLs are 2,000 characters long. What key do you use?
options:
  - The full URL, because readability matters most
  - text: A prefix and a hash of the URL, such as cache:url:<16 hex characters>
    correct: true
  - A random number
  - The URL with the query string cut off
explain: A hash gives a short, fixed-length name that still identifies the URL; cutting the query string would collide.
```

```task
id: name-scheme
title: Keys for an order
goal: |
  Order 1007 has a status, a set of item IDs, and an owner. Store them following the scheme `type:id:detail`: a string `order:1007:status` with `paid`, a set `order:1007:items` holding `product:3` and `product:9`, and a string `order:1007:owner` with `user:42`.
hints:
  - '`SET` for the strings, `SADD` for the set.'
checks:
  - name: the status and owner are set
    run: redis-cli --raw MGET order:1007:status order:1007:owner
    expect: |
      paid
      user:42
  - name: the items set holds the two products
    run: redis-cli --raw SMEMBERS order:1007:items | sort
    expect: |
      product:3
      product:9
solution: |
  redis-cli SET order:1007:status paid
  redis-cli SADD order:1007:items product:3 product:9
  redis-cli SET order:1007:owner user:42
```
