---
id: ranking
title: Ranking players
summary: "Build a game leaderboard service in TypeScript on one sorted set: record scores by adding points or keeping a best, read the top ten with player names, page through the board, find a player's rank and the players around them, and see why all of it stays fast at a million players."
minutes: 40
objectives:
  - Record scores with `ZINCRBY` for running totals and `ZADD GT` for personal bests
  - Read the top of the board with names, joining a sorted set to hashes in one pipelined round trip
  - Find a player's rank with `ZREVRANK`, and the players around them with a rank range
  - Page through a board, and explain the cost of each operation at a million members
sources:
  - title: "Leaderboard with Redis"
    url: https://redis.io/docs/latest/develop/use-cases/leaderboard/
  - title: "Leaderboard in Node.js"
    url: https://redis.io/docs/latest/develop/use-cases/leaderboard/nodejs/
---

## Setup

```console runnable
$ mkdir -p ~/app/games && cd ~/app/games && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
```

## One sorted set is a leaderboard

A leaderboard needs scores kept in order while they change constantly, the top of the list on every page view, and any player's position on demand. A sorted set ([[sorted-sets]]) does all three: members are kept ordered by score in a skip list, so updates, rank lookups and range reads all take O(log N).

The players are the lab's 200 users. The board stores their ids, `user:1` to `user:200`, and their names stay in the user hashes.

## The service

```console runnable
$ cat > board.ts <<'EOF'
import { createClient } from 'redis'

export const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

export type Entry = { rank: number, player: string, name: string, score: number }

export async function addPoints(board: string, player: string, points: number): Promise<number> {
  return redis.zIncrBy(board, points, player)
}

export async function submitBest(board: string, player: string, score: number): Promise<boolean> {
  return (await redis.zAdd(board, { score, value: player }, { comparison: 'GT', CH: true })) === 1
}

async function withNames(board: string, firstRank: number, start: number, stop: number): Promise<Entry[]> {
  const rows = await redis.zRangeWithScores(board, start, stop, { REV: true })
  const names = await Promise.all(rows.map((r) => redis.hGet(r.value, 'name')))
  return rows.map((r, i) => ({ rank: firstRank + i, player: r.value, name: names[i] ?? '?', score: r.score }))
}

export function top(board: string, n: number): Promise<Entry[]> {
  return withNames(board, 1, 0, n - 1)
}

export function page(board: string, pageNo: number, size: number): Promise<Entry[]> {
  const start = (pageNo - 1) * size
  return withNames(board, start + 1, start, start + size - 1)
}

export async function rankOf(board: string, player: string): Promise<{ rank: number, score: number } | null> {
  const [rank, score] = await Promise.all([redis.zRevRank(board, player), redis.zScore(board, player)])
  return rank === null || score === null ? null : { rank: rank + 1, score }
}

export async function around(board: string, player: string, k: number): Promise<Entry[]> {
  const rank = await redis.zRevRank(board, player)
  if (rank === null) return []
  const start = Math.max(rank - k, 0)
  return withNames(board, start + 1, start, rank + k)
}
EOF
```

- **`addPoints`** uses `ZINCRBY`: a running total, as in a game where every match adds points. It creates the member at 0 if needed.
- **`submitBest`** uses `ZADD` with `GT`, which only ever raises a score: a personal best, as in an arcade where only your highest run counts. `CH` makes the reply count changed members, so it says whether this was a new best.
- **`withNames`** reads a slice of the board by rank, highest first (`REV`), with scores, then fetches each player's name. `Promise.all` sends the `HGET`s together in one pipelined round trip ([[node-redis]]).
- **Ranks** from Redis start at 0; the service adds 1 for people.

## A season of scores

```console runnable
$ cat > season.ts <<'EOF'
import { addPoints, submitBest, top, rankOf, around, page, redis } from './board.ts'

await redis.del(['lb:season', 'lb:arcade'])
let seed = 7
const random = () => (seed = (seed * 48271) % 2147483647) / 2147483647

for (let match = 0; match < 5000; match++) {
  const player = `user:${1 + Math.floor(random() * 200)}`
  await addPoints('lb:season', player, 10 + Math.floor(random() * 90))
}
console.log('top 5:')
for (const e of await top('lb:season', 5)) console.log(`  ${e.rank}. ${e.name} (${e.player}) ${e.score}`)

console.log('user:42:', await rankOf('lb:season', 'user:42'))
console.log('around user:42:')
for (const e of await around('lb:season', 'user:42', 2)) console.log(`  ${e.rank}. ${e.name} ${e.score}`)
console.log('page 20 of 10 per page:', (await page('lb:season', 20, 10)).map((e) => e.rank).join(' '))

console.log('new best?', await submitBest('lb:arcade', 'user:7', 1200), await submitBest('lb:arcade', 'user:7', 900), await submitBest('lb:arcade', 'user:7', 1500))
console.log('user:7 best:', await redis.zScore('lb:arcade', 'user:7'))
await redis.close()
EOF

$ node season.ts
top 5:
  1. Ivan Eriksen (user:24) 2362
  2. Priya Costa (user:39) 2036
  3. Lena Lopez (user:69) 2021
  4. Jun Moreau (user:78) 1935
  5. Rosa Petrov (user:16) 1896
user:42: { rank: 64, score: 1479 }
around user:42:
  62. Rosa Haddad 1499
  63. Eli Diallo 1498
  64. Quinn Brandt 1479
  65. Ivan Rossi 1478
  66. Tara Diallo 1474
page 20 of 10 per page: 191 192 193 194 195 196 197 198 199 200
new best? true false true
user:7 best: 1500
```

5,000 matches were recorded with `ZINCRBY`, and the board answered every question with one or two round trips. "Around me" is what a game shows a player who is not in the top ten: their own row with two above and two below, found by turning the player's rank into a rank range. The arcade board kept user 7's best: 900 did not replace 1200, and 1500 did.

The same reads from `redis-cli`:

```console runnable
$ redis-cli ZREVRANGE lb:season 0 2 WITHSCORES
1) "user:24"
2) "2362"
3) "user:39"
4) "2036"
5) "user:69"
6) "2021"

$ redis-cli ZREVRANK lb:season user:42 WITHSCORE
1) (integer) 63
2) "1479"

$ redis-cli ZCARD lb:season
(integer) 200

$ redis-cli ZCOUNT lb:season 1500 +inf
(integer) 61
```

`ZREVRANK ... WITHSCORE` returns the 0-based rank and the score together. `ZCOUNT` answers "how many players scored at least 1,500".

## At a million players

```console runnable
$ cat > scale.ts <<'EOF'
import { redis } from './board.ts'

await redis.del('lb:big')
const N = 1_000_000
let start = Date.now()
for (let i = 0; i < N; i += 10000) {
  const batch = Array.from({ length: 10000 }, (_, j) => ({ score: ((i + j) * 7919) % 1000003, value: `p${i + j}` }))
  await redis.zAdd('lb:big', batch)
}
console.log(`loaded ${await redis.zCard('lb:big')} players in ${Date.now() - start} ms`)

const time = async (label: string, f: () => Promise<unknown>) => {
  const t = performance.now()
  for (let i = 0; i < 1000; i++) await f()
  console.log(`${label}: ${((performance.now() - t) / 1000).toFixed(3)} ms per call`)
}
await time('ZINCRBY', () => redis.zIncrBy('lb:big', 5, `p${Math.floor(Math.random() * N)}`))
await time('ZREVRANK', () => redis.zRevRank('lb:big', `p${Math.floor(Math.random() * N)}`))
await time('top 10  ', () => redis.zRangeWithScores('lb:big', 0, 9, { REV: true }))
console.log('memory:', Math.round((await redis.memoryUsage('lb:big') ?? 0) / 1024 / 1024), 'MB')
await redis.unlink('lb:big')
await redis.close()
EOF

$ node scale.ts
loaded 1000000 players in 7641 ms
ZINCRBY: 1.036 ms per call
ZREVRANK: 0.868 ms per call
top 10  : 0.704 ms per call
memory: 73 MB

$ tsc -p . && echo types ok
types ok
```

With a million members, every operation still took about one round trip, around a millisecond in this sandbox; the work inside Redis is O(log N), a few dozen steps. The cost is memory, about 75 bytes per member here, so a board of tens of millions needs gigabytes. Deep paging is the one slow pattern: `ZRANGE` from rank 500,000 still finds the start in O(log N), but returns everything after it up to the stop, so pages must stay small.

```mistakes
- **Ranks off by one.** ZREVRANK is 0-based; show rank + 1.
- **Storing names in the sorted set member.** A rename breaks the entry; store ids and look names up.
- **ZADD for a personal best without GT.** A worse run overwrites the best.
- **Fetching names one round trip at a time.** Pipeline them with Promise.all.
- **Reading the whole board to find one player.** ZREVRANK finds them in O(log N).
```

## Practice

```quiz
id: rk-gt
question: Which command keeps only a player's best score?
options:
  - ZINCRBY
  - text: ZADD with GT
    correct: true
  - ZADD with NX
  - ZUNIONSTORE
explain: GT updates only when the new score is greater.
```

```quiz
id: rk-rank
question: ZREVRANK lb user:9 returns 0. What does that mean?
options:
  - user:9 is not on the board
  - text: user:9 has the highest score
    correct: true
  - user:9 has the lowest score
  - The board is empty
explain: Ranks are 0-based, highest first with REV.
```

```quiz
id: rk-around
question: user:9 is at 0-based rank 41. Which ZRANGE ... REV indexes show them with 3 players above and below?
options:
  - 41 47
  - text: 38 44
    correct: true
  - 0 44
  - 38 41
explain: rank − k to rank + k.
```

```quiz
id: rk-cost
question: How does the time of ZREVRANK grow with the number of players?
options:
  - Linearly
  - text: Logarithmically
    correct: true
  - It is constant
  - Quadratically
explain: The skip list finds a member's position in O(log N).
```

```task
id: rk-weekly
title: Top three with names
goal: |
  In `~/app/games`, write `podium.ts`: it reads the top 3 of the sorted set `lb:lab` (highest first) and prints one line per player, `<rank>. <name> <score>`, where the name comes from the player's hash. The board is set up for you.
setup: |
  mkdir -p /home/learner/app/games
  cd /home/learner/app/games
  echo '{ "type": "module" }' > package.json
  printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
  rm -f podium.ts
  chown -R learner:learner /home/learner/app
  redis-cli DEL lb:lab >/dev/null
  redis-cli ZADD lb:lab 310 user:11 950 user:4 720 user:19 880 user:8 150 user:2 >/dev/null
hints:
  - "`await redis.zRangeWithScores('lb:lab', 0, 2, { REV: true })`"
  - "`await redis.hGet(row.value, 'name')` for each row."
checks:
  - name: the podium is right
    run: cd /home/learner/app/games && node podium.ts > /tmp/podium.out; printf '1. %s 950\n2. %s 880\n3. %s 720\n' "$(redis-cli HGET user:4 name)" "$(redis-cli HGET user:8 name)" "$(redis-cli HGET user:19 name)" | diff - /tmp/podium.out > /dev/null && echo match
    expect: match
  - name: it type-checks
    run: cd /home/learner/app/games && tsc -p . && echo ok
    expect: ok
solution: |
  cd ~/app/games
  cat > podium.ts <<'EOF'
  import { createClient } from 'redis'

  const redis = createClient()
  redis.on('error', (err) => console.error('Redis error:', err.message))
  await redis.connect()
  const rows = await redis.zRangeWithScores('lb:lab', 0, 2, { REV: true })
  const names = await Promise.all(rows.map((r) => redis.hGet(r.value, 'name')))
  rows.forEach((r, i) => console.log(`${i + 1}. ${names[i]} ${r.score}`))
  await redis.close()
  EOF
  node podium.ts
```
