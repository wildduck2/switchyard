---
id: random-members
title: Random members and scanning
summary: "Draw from a set at random: SRANDMEMBER to look without taking, with distinct or repeating counts, and SPOP to take, one or several. Iterate a large set with SSCAN. Build a lottery, a random sample and a deck of cards."
minutes: 25
objectives:
  - Return random members with `SRANDMEMBER`, with positive and negative counts
  - Remove and return random members with `SPOP`, one or several
  - Iterate a set with `SSCAN`, with `MATCH` and `COUNT`
  - Choose between SRANDMEMBER and SPOP for a draw that must not repeat
sources:
  - title: "SRANDMEMBER"
    url: https://redis.io/docs/latest/commands/srandmember/
  - title: "SPOP"
    url: https://redis.io/docs/latest/commands/spop/
  - title: "SSCAN"
    url: https://redis.io/docs/latest/commands/sscan/
---

## SRANDMEMBER: look without taking

```console runnable
$ redis-cli SADD colours red orange yellow green blue indigo violet
(integer) 7

$ redis-cli SRANDMEMBER colours
"indigo"

$ redis-cli SRANDMEMBER colours 3
1) "orange"
2) "blue"
3) "violet"

$ redis-cli SRANDMEMBER colours -10
 1) "yellow"
 2) "red"
 3) "red"
 4) "green"
 5) "indigo"
 6) "orange"
 7) "orange"
 8) "orange"
 9) "violet"
10) "green"

$ redis-cli SCARD colours
(integer) 7
```

The counts follow the same rule as `HRANDFIELD`: no count returns one member; a **positive** count returns that many **distinct** members, at most the whole set; a **negative** count returns exactly that many, **with possible repeats**. The set is unchanged: `SCARD` is still 7.

## SPOP: take

`SPOP` removes the members it returns:

```console runnable
$ for c in A K Q J 10 9 8 7; do for s in S H D C; do echo "SADD deck $c$s"; done; done | redis-cli --pipe > /dev/null

$ redis-cli SCARD deck
(integer) 32

$ redis-cli SPOP deck 5
1) "AH"
2) "AD"
3) "KD"
4) "QC"
5) "10D"

$ redis-cli SCARD deck
(integer) 27
```

A hand of five dealt from a 32-card deck, and the deck has 27 left. Two players popping at the same time never get the same card, because each `SPOP` is atomic. That makes `SPOP` the tool for a draw that must not repeat: a raffle, assigning unique codes, picking a winner. `SRANDMEMBER` is for sampling, where taking would be wrong.

## SSCAN

`SSCAN key cursor [MATCH pattern] [COUNT n]` iterates a set with the usual cursor rules. A small set (an intset or a listpack) comes back whole in one call:

```console runnable
$ redis-cli SSCAN deck 0 MATCH '*H' COUNT 100
1) "0"
2) 1) "KH"
   2) "QH"
   3) "JH"
   4) "10H"
   5) "9H"
   6) "8H"
   7) "7H"
```

```mistakes
- **Using `SRANDMEMBER` for a draw that must not repeat across clients.** Two clients can draw the same member. Use `SPOP`.
- **Expecting a positive count to repeat.** Positive counts are distinct; negative ones may repeat.
- **Expecting `SPOP` with a count larger than the set to fail.** It returns the whole set and deletes the key.
```

## Practice

```quiz
id: rm-spop-vs
question: Two servers each draw a raffle winner from the same set at the same time. Which command guarantees they draw different people?
options:
  - SRANDMEMBER
  - text: SPOP
    correct: true
  - SMEMBERS
  - SSCAN
explain: SPOP removes what it returns, atomically.
```

```quiz
id: rm-negative
question: A set has 3 members. How many does SRANDMEMBER s -7 return?
options:
  - '3'
  - text: '7, with repeats'
    correct: true
  - '0'
  - An error
explain: Negative counts return exactly that many and may repeat.
```

```task
id: rm-raffle
title: Draw three winners
goal: |
  `raffle:entries` holds ten entrants. Draw three winners so that none can be drawn again, and store them in the set `raffle:winners`. Seven entrants must remain.
setup: |
  redis-cli DEL raffle:entries raffle:winners >/dev/null
  redis-cli SADD raffle:entries e1 e2 e3 e4 e5 e6 e7 e8 e9 e10 >/dev/null
hints:
  - '`redis-cli --raw SPOP raffle:entries 3` prints the winners one per line.'
  - '`SADD raffle:winners $(...)` stores them.'
checks:
  - name: three winners and seven left
    run: redis-cli --raw SCARD raffle:winners; redis-cli --raw SCARD raffle:entries
    expect: |
      3
      7
  - name: no winner is still an entrant
    run: redis-cli --raw SINTERCARD 2 raffle:winners raffle:entries
    expect: "0"
solution: |
  redis-cli SADD raffle:winners $(redis-cli --raw SPOP raffle:entries 3)
```
