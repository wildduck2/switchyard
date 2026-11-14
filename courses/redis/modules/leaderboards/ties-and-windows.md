---
id: ties-and-windows
title: Ties, time windows and friends
summary: "Make a leaderboard fair and current. Break ties by who got there first with a composite score, give tied players a shared rank with ZCOUNT, keep a board per day and combine days into weekly boards with ZUNIONSTORE (sum, best, and the days played with AGGREGATE COUNT), and build a friends-only board with ZINTERSTORE."
minutes: 40
objectives:
  - Explain how a sorted set orders equal scores, and break ties by time with a composite score
  - Give tied players a shared rank with `ZCOUNT`
  - Keep daily boards that expire, and build weekly boards with `ZUNIONSTORE` and `ZUNION`
  - Choose `SUM`, `MAX`, `COUNT` and `WEIGHTS` for a combined board
  - Build a friends board with `ZINTERSTORE` and a set of friends
sources:
  - title: "Leaderboard with Redis"
    url: https://redis.io/docs/latest/develop/use-cases/leaderboard/
  - title: "ZUNIONSTORE"
    url: https://redis.io/docs/latest/commands/zunionstore/
  - title: "ZINTERSTORE"
    url: https://redis.io/docs/latest/commands/zinterstore/
---

## Setup

```console runnable
$ mkdir -p ~/app/games && cd ~/app/games && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
```

## How ties fall

Members with the same score are ordered by the member string, byte by byte. With `REV`, that order reverses too:

```console runnable
$ redis-cli DEL lb:ties > /dev/null; redis-cli ZADD lb:ties 500 user:30 500 user:4 500 user:120 900 user:8
(integer) 4

$ redis-cli ZREVRANGE lb:ties 0 -1 WITHSCORES
1) "user:8"
2) "900"
3) "user:4"
4) "500"
5) "user:30"
6) "500"
7) "user:120"
8) "500"
```

The three players on 500 came out as `user:4`, `user:30`, `user:120`: reverse byte order of their names, since `"4"` sorts after `"3"`, which sorts after `"1"`. That is consistent but meaningless. Games usually want the player who reached the score first to rank higher.

## Breaking ties by time

A score is a 64-bit float, which holds integers exactly up to 2^53. That leaves room to pack two numbers into one: the points in the high part, and in the low part a value that is larger the **earlier** the score was set. Then a higher score still wins, and among equal points the earlier one sorts higher:

```console runnable
$ cat > fair.ts <<'EOF'
import { createClient } from 'redis'

const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

const SEASON_START = Date.UTC(2026, 10, 1) / 1000
const SLOTS = 2 ** 25

export const encode = (points: number, at: Date) => points * SLOTS + (SLOTS - 1 - (Math.floor(at.getTime() / 1000) - SEASON_START))
export const decode = (score: number) => Math.floor(score / SLOTS)

await redis.del('lb:fair')
await redis.zAdd('lb:fair', [
  { value: 'user:30', score: encode(500, new Date('2026-11-03T09:00:00Z')) },
  { value: 'user:4', score: encode(500, new Date('2026-11-05T18:30:00Z')) },
  { value: 'user:120', score: encode(500, new Date('2026-11-02T12:15:00Z')) },
  { value: 'user:8', score: encode(900, new Date('2026-11-10T08:00:00Z')) },
])
for (const r of await redis.zRangeWithScores('lb:fair', 0, -1, { REV: true })) console.log(r.value, decode(r.score), r.score)
await redis.close()
EOF

$ node fair.ts
user:8 900 30231736831
user:120 500 16810639931
user:30 500 16810565231
user:4 500 16810358231
```

The low part counts down from 2^25 − 1 by the seconds since the season began, so it stays positive for about a year, 2^25 seconds being 388 days. Points up to 2^28, over 268 million, still fit in 2^53. Now `user:120`, first to 500 on 2 November, ranks above the others; `decode` recovers the points for display.

## Shared ranks

Sometimes ties should share a place instead: three players on 500 are all second, and the next one is fifth, the "1224" style of ranking in sport. A player's shared rank is one plus the number of players with a strictly higher score, which `ZCOUNT` gives with an exclusive bound, `(`:

```console runnable
$ redis-cli ZCOUNT lb:ties '(500' +inf
(integer) 1

$ for p in user:8 user:4 user:30 user:120; do s=$(redis-cli ZSCORE lb:ties $p); echo "$p shared rank $(( $(redis-cli ZCOUNT lb:ties "($s" +inf) + 1 ))"; done
user:8 shared rank 1
user:4 shared rank 2
user:30 shared rank 2
user:120 shared rank 2
```

Only `user:8` scored more than 500, so all three on 500 share rank 2. `ZCOUNT` is O(log N) too.

## Boards per day, combined per week

A single all-time board soon belongs to the players who started first. Games keep boards per period: a key per day, `lb:daily:2026-11-13`, that expires after a week or so, and weekly or monthly boards built from them. `ZUNIONSTORE` combines sorted sets into a new one, and `AGGREGATE` says how scores of the same member combine:

- **`SUM`** (the default): weekly totals.
- **`MAX`**: each player's best day.
- **`MIN`**: the worst.
- **`COUNT`** (8.8): how many of the sets contain the member, here the number of days played.

`WEIGHTS` multiplies each input set's scores first, for instance to make recent days count more.

```console runnable
$ cat > week.ts <<'EOF'
import { createClient } from 'redis'

const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

let seed = 11
const random = () => (seed = (seed * 48271) % 2147483647) / 2147483647
type NonEmpty<T> = [T, ...T[]]
const days = Array.from({ length: 7 }, (_, i) => `lb:daily:2026-11-${String(7 + i).padStart(2, '0')}`) as NonEmpty<string>
await redis.del(days)
for (const day of days) {
  for (let i = 0; i < 300; i++) await redis.zIncrBy(day, 10 + Math.floor(random() * 50), `user:${1 + Math.floor(random() * 40)}`)
  await redis.expire(day, 8 * 86400)
}

const show = async (key: string, label: string) => {
  const rows = await redis.zRangeWithScores(key, 0, 2, { REV: true })
  console.log(label.padEnd(14), rows.map((r) => `${r.value}=${r.score}`).join('  '))
}
await redis.zUnionStore('lb:week:sum', days)
await show('lb:week:sum', 'weekly total')
await redis.zUnionStore('lb:week:best', days, { AGGREGATE: 'MAX' })
await show('lb:week:best', 'best day')
await redis.zUnionStore('lb:week:days', days, { AGGREGATE: 'COUNT' })
console.log('days played'.padEnd(14), 'user:7 played', await redis.zScore('lb:week:days', 'user:7'), 'of 7 days')

const recent = days.map((key, i) => ({ key, weight: i === 6 ? 2 : 1 })) as NonEmpty<{ key: string, weight: number }>
await redis.zUnionStore('lb:week:recent', recent)
await show('lb:week:recent', 'last day x2')
for (const k of ['lb:week:sum', 'lb:week:best', 'lb:week:days', 'lb:week:recent']) await redis.expire(k, 3600)
await redis.close()
EOF

$ node week.ts
weekly total   user:28=2434  user:14=2285  user:26=2228
best day       user:6=557  user:9=526  user:25=503
days played    user:7 played 7 of 7 days
last day x2    user:28=2896  user:14=2577  user:21=2545

$ redis-cli TTL lb:daily:2026-11-13
(integer) 691200
```

node-redis types a list of keys as a non-empty array, so the arrays built with `Array.from` and `map` are cast to `NonEmpty`. Four boards from the same seven days. Each combined board is a new key, so it is computed once (say, every few minutes) and read many times; it gets an expiry so stale ones clean themselves up. For a one-off question, `ZUNION` returns the combined result without storing it:

```console runnable
$ redis-cli ZUNION 2 lb:daily:2026-11-12 lb:daily:2026-11-13 WITHSCORES | head -4
user:32
267
user:18
331
```

`ZUNION` returns members lowest first; there is no `REV` option, so a top list needs `ZUNIONSTORE` and then `ZRANGE ... REV`.

## A friends board

Players care most about their friends. Keep each player's friends in a set, and intersect it with the board: `ZINTERSTORE` keeps only members present in every input. A plain set counts as a sorted set whose scores are all 1, so `WEIGHTS 1 0` keeps the board's scores and ignores the set's:

```console runnable
$ redis-cli DEL friends:user:7 > /dev/null; redis-cli SADD friends:user:7 user:7 user:9 user:12 user:24 user:33
(integer) 5

$ redis-cli ZINTERSTORE lb:friends:user:7 2 lb:week:sum friends:user:7 WEIGHTS 1 0
(integer) 5

$ redis-cli ZREVRANGE lb:friends:user:7 0 -1 WITHSCORES
 1) "user:33"
 2) "1939"
 3) "user:12"
 4) "1924"
 5) "user:7"
 6) "1917"
 7) "user:24"
 8) "1803"
 9) "user:9"
10) "1754"

$ redis-cli EXPIRE lb:friends:user:7 300
(integer) 1

$ tsc -p . && echo types ok
types ok
```

Five players, ranked among themselves with their weekly totals; the player is in their own friends set so they appear too. The cost of `ZINTERSTORE` grows with the smallest input times the number of inputs, so a friends list of a few hundred against a board of millions is still quick, and a short expiry lets it be reused across page views.

```mistakes
- **Leaving ties to member order.** Equal scores sort by member bytes; encode time into the score if order matters.
- **Packing numbers past 2^53.** The float loses the low part; check the ranges of both halves.
- **Daily boards without an expiry.** Old days pile up forever.
- **Rebuilding the weekly board on every page view.** ZUNIONSTORE once, read many times, expire it.
- **Forgetting WEIGHTS 1 0 with a friends set.** The set's scores of 1 are added to every friend's score.
```

## Practice

```quiz
id: tw-ties
question: Without tie-breaking, how does ZREVRANGE order members with equal scores?
options:
  - By insertion time
  - text: By the member strings, in reverse byte order
    correct: true
  - Randomly
  - By their TTL
explain: Consistent but meaningless.
```

```quiz
id: tw-composite
question: In the composite score, why does the low part count down from 2^25 − 1 instead of up?
options:
  - To save bits
  - text: So that among equal points, the earlier score is larger and ranks higher
    correct: true
  - Floats cannot count up
  - To expire old scores
explain: Higher scores rank first with REV.
```

```quiz
id: tw-shared
question: Scores are 900, 500, 500, 500, 300. What is the shared rank of the player on 300?
options:
  - "3"
  - "2"
  - text: "5"
    correct: true
  - "4"
explain: Four players scored more, so ZCOUNT gives 4, plus 1.
```

```quiz
id: tw-count
question: Which AGGREGATE gives the number of daily boards a player appears on?
options:
  - SUM
  - MAX
  - text: COUNT
    correct: true
  - MIN
explain: Added in 8.8.
```

```quiz
id: tw-weights
question: Why WEIGHTS 1 0 in ZINTERSTORE with a board and a friends set?
options:
  - To sort by friends
  - text: So the friends set's scores of 1 do not change the board's scores
    correct: true
  - To drop non-friends
  - It is required for sets
explain: The intersection does the filtering; the weights keep the scores.
```

```task
id: tw-month
title: A two-day best board
goal: |
  The daily boards `lb:lab:d1` and `lb:lab:d2` are set up for you. Build `lb:lab:best` holding each player's best single-day score across the two days, and give it a TTL of 3600 seconds.
setup: |
  redis-cli DEL lb:lab:d1 lb:lab:d2 lb:lab:best >/dev/null
  redis-cli ZADD lb:lab:d1 120 user:1 300 user:2 80 user:3 >/dev/null
  redis-cli ZADD lb:lab:d2 200 user:1 150 user:2 90 user:4 >/dev/null
hints:
  - "`ZUNIONSTORE lb:lab:best 2 lb:lab:d1 lb:lab:d2 AGGREGATE MAX`"
checks:
  - name: each player's best day
    run: redis-cli ZREVRANGE lb:lab:best 0 -1 WITHSCORES
    expect: |
      user:2
      300
      user:1
      200
      user:4
      90
      user:3
      80
  - name: it expires within an hour
    run: t=$(redis-cli TTL lb:lab:best); [ "$t" -gt 0 ] && [ "$t" -le 3600 ] && echo ok
    expect: ok
solution: |
  redis-cli ZUNIONSTORE lb:lab:best 2 lb:lab:d1 lb:lab:d2 AGGREGATE MAX
  redis-cli EXPIRE lb:lab:best 3600
```
