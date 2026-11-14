---
id: scanning-hashes
title: Scanning and sampling a hash
summary: "Iterate a large hash with HSCAN, with MATCH, COUNT and NOVALUES, and sample it with HRANDFIELD: one field, several distinct ones, several with repeats, with or without their values."
minutes: 25
objectives:
  - Iterate a hash with `HSCAN`, and say why a small hash returns everything at once
  - Filter with `MATCH`, and return field names only with `NOVALUES`
  - Sample fields with `HRANDFIELD`, with a positive count, a negative count and `WITHVALUES`
sources:
  - title: "HSCAN"
    url: https://redis.io/docs/latest/commands/hscan/
  - title: "HRANDFIELD"
    url: https://redis.io/docs/latest/commands/hrandfield/
---

## HSCAN

`HSCAN key cursor [MATCH pattern] [COUNT n] [NOVALUES]` iterates a hash's fields with the same cursor rules as `SCAN`: start at 0, stop when the cursor returns to 0, expect duplicates if the hash changes. Build a hash of 1,000 fields and scan it:

```console runnable
$ for i in $(seq 1 1000); do echo "HSET big f$i v$i"; done | redis-cli --pipe > /dev/null

$ redis-cli HSCAN big 0 COUNT 4 | head -9
256
f786
v786
f605
v605
f86
v86
f952
v952

$ redis-cli HSCAN big 0 MATCH 'f99?' COUNT 1000 NOVALUES
1) "0"
2)  1) "f995"
    2) "f996"
    3) "f991"
    4) "f992"
    5) "f997"
    6) "f993"
    7) "f994"
    8) "f999"
    9) "f990"
   10) "f998"
```

The first call returned a cursor and a few field-value pairs. The second walked the hash in one go (`COUNT 1000`), kept only fields matching `f99?`, and with `NOVALUES` (7.4) returned the names alone.

A small hash is stored as one listpack, and `HSCAN` on it returns everything in the first call with cursor 0, whatever `COUNT` says:

```console runnable
$ redis-cli HSCAN user:1 0 COUNT 2
1) "0"
2)  1) "name"
    2) "Tara Fischer"
    3) "email"
    4) "tara.fischer1@example.com"
    5) "country"
    6) "MX"
    7) "plan"
    8) "team"
    9) "signup"
   10) "2025-03-23"
   11) "visits"
   12) "8"
```

## HRANDFIELD

`HRANDFIELD` returns random fields, which suits sampling, A/B selection and showing a random item from a set of options stored in a hash:

```console runnable
$ redis-cli HRANDFIELD user:1
"visits"

$ redis-cli HRANDFIELD user:1 3
1) "name"
2) "country"
3) "visits"

$ redis-cli HRANDFIELD user:1 -8
1) "plan"
2) "email"
3) "signup"
4) "visits"
5) "email"
6) "visits"
7) "name"
8) "plan"

$ redis-cli HRANDFIELD user:1 2 WITHVALUES
1) "country"
2) "MX"
3) "signup"
4) "2025-03-23"
```

- No count: one random field.
- **A positive count**: that many **distinct** fields, or all of them if the hash has fewer.
- **A negative count**: that many fields **with possible repeats**, so `-8` returned 8 from a hash of 6.
- **`WITHVALUES`**: each field followed by its value.

```mistakes
- **Using `HKEYS` to page through a huge hash.** Use `HSCAN`.
- **Expecting `COUNT` to page a small hash.** A listpack-encoded hash comes back whole.
- **Expecting `HRANDFIELD` with a positive count to repeat.** Positive counts are distinct; negative ones may repeat.
```

## Practice

```quiz
id: hs-negative
question: A hash has 3 fields. How many does HRANDFIELD h -5 return?
options:
  - '3'
  - text: '5, some repeated'
    correct: true
  - '0'
  - An error
explain: A negative count returns exactly that many, with repeats allowed.
```

```quiz
id: hs-novalues
question: What does NOVALUES do in HSCAN?
options:
  - Skips fields with empty values
  - text: Returns field names without their values
    correct: true
  - Returns only the count
  - Deletes the values
explain: Added in 7.4, it halves the reply when only names are needed.
```

```task
id: hs-matching-fields
title: Find the matching fields
goal: |
  `inventory` holds a field per product code. Write the names of every field that starts with `sku-9`, without values, sorted, to `~/lab/sku9.txt`, using HSCAN.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL inventory >/dev/null
  for i in 1 2 3 4 5 6 7 8 9; do redis-cli HSET inventory sku-1$i 5 sku-9$i 3 >/dev/null; done
hints:
  - "`redis-cli --raw HSCAN inventory 0 MATCH 'sku-9*' COUNT 1000 NOVALUES` prints the cursor, then the names."
  - '`tail -n +2` drops the cursor line.'
checks:
  - name: sku9.txt lists sku-91 to sku-99
    run: cat /home/learner/lab/sku9.txt | tr '\n' ' '
    expect: sku-91 sku-92 sku-93 sku-94 sku-95 sku-96 sku-97 sku-98 sku-99
solution: |
  redis-cli --raw HSCAN inventory 0 MATCH 'sku-9*' COUNT 1000 NOVALUES | tail -n +2 | sort > ~/lab/sku9.txt
```
