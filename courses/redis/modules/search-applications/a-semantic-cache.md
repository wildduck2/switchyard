---
id: a-semantic-cache
title: A semantic cache
summary: "Cache answers by meaning instead of by exact text. Embed each question with a local model, look for a stored question within a distance threshold with a KNN query, and return its answer instead of calling a slow, expensive language model. Tune the threshold from real distances, scope the cache per tenant with a tag filter, and expire entries."
minutes: 40
objectives:
  - Embed text in-process with a local model, and store question vectors in hashes
  - Look up a cached answer with KNN and a distance threshold
  - Measure the distances of paraphrases and of different questions, and choose a threshold
  - Scope cache entries with a tag pre-filter, and expire them with a TTL
sources:
  - title: "Semantic cache with Redis"
    url: https://redis.io/docs/latest/develop/use-cases/semantic-cache/
  - title: "Semantic cache in Node.js"
    url: https://redis.io/docs/latest/develop/use-cases/semantic-cache/nodejs/
---

## Setup

The sandbox ships the all-MiniLM-L6-v2 embedding model and transformers.js, which runs it, offline. A link in the project's `node_modules` lets TypeScript import the library, and `embedder.ts` loads the model once and turns text into 384 float32s, packed as bytes for Redis:

```console runnable
$ mkdir -p ~/app/search/node_modules && cd ~/app/search && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json

$ ln -sfn /usr/local/lib/redis-apps/node_modules/@huggingface node_modules/@huggingface

$ cat > embedder.ts <<'EOF'
import { pipeline, env } from '@huggingface/transformers'

env.allowRemoteModels = false
env.localModelPath = '/usr/local/lib/redis-apps/models/'
const extract = await pipeline('feature-extraction', 'Xenova/all-MiniLM-L6-v2', { dtype: 'q8' })

export async function embed(text: string): Promise<Buffer> {
  const output = await extract(text, { pooling: 'mean', normalize: true })
  return Buffer.from(Float32Array.from(output.data as Float32Array).buffer)
}
EOF
```

This is the model that embedded the lab's `doc:` articles ([[vector-search]]). Vectors from it are normalised, so cosine distance runs from 0, the same meaning, towards 1 and beyond for unrelated texts.

## Why cache by meaning

A call to a large language model costs money and takes seconds. Support bots answer the same questions all day, but rarely in the same words: "How do I reset my password?", "I forgot my password, what now?". A cache keyed on the exact text misses both times. A **semantic cache** stores each question's embedding with its answer, and serves a new question from the cache when a stored one is close enough in meaning.

## The cache

```console runnable
$ cat > semcache.ts <<'EOF'
import { createClient, SCHEMA_FIELD_TYPE, SCHEMA_VECTOR_FIELD_ALGORITHM } from 'redis'
import { createHash } from 'node:crypto'
import { embed } from './embedder.ts'

export const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

const INDEX = 'app:semcache'

export async function createIndex(): Promise<void> {
  await redis.ft.dropIndex(INDEX, { DD: true }).catch(() => {})
  await redis.ft.create(INDEX, {
    tenant: SCHEMA_FIELD_TYPE.TAG,
    embedding: { type: SCHEMA_FIELD_TYPE.VECTOR, ALGORITHM: SCHEMA_VECTOR_FIELD_ALGORITHM.HNSW, TYPE: 'FLOAT32', DIM: 384, DISTANCE_METRIC: 'COSINE' },
  }, { ON: 'HASH', PREFIX: 'semcache:' })
}

async function slowModel(question: string): Promise<string> {
  await new Promise((resolve) => setTimeout(resolve, 1500))
  return `(generated answer to "${question}")`
}

export async function ask(tenant: string, question: string, threshold: number) {
  const start = Date.now()
  const vector = await embed(question)
  const found = await redis.ft.search(INDEX, `(@tenant:{${tenant}})=>[KNN 1 @embedding $vec AS dist]`, {
    PARAMS: { vec: vector },
    RETURN: ['question', 'answer', 'dist'],
    DIALECT: 2,
  })
  const best = found.documents[0]
  const distance = best ? Number(best.value.dist) : Infinity
  if (best && distance <= threshold) {
    return { hit: true, distance, answer: String(best.value.answer), cachedQuestion: String(best.value.question), ms: Date.now() - start }
  }
  const answer = await slowModel(question)
  const key = `semcache:${tenant}:${createHash('sha1').update(question).digest('hex').slice(0, 12)}`
  await redis.multi()
    .hSet(key, { tenant, question, answer, embedding: vector })
    .expire(key, 3600)
    .exec()
  return { hit: false, distance, answer, cachedQuestion: '', ms: Date.now() - start }
}
EOF
```

`ask` embeds the question and runs a KNN query for the single nearest cached question of the same tenant. If it lies within `threshold`, the cached answer is returned. Otherwise the slow model, here a 1.5-second stand-in for a real language model call, answers, and the question, its vector and the answer are stored in a hash ([[hashes]]) that expires after an hour. The index covers only the tag and the vector; the question and answer are plain hash fields, returned but not searched.

## Measuring the distances

The threshold is the whole game: too tight and paraphrases miss; too loose and a different question gets a wrong answer. Ask a set of questions and look at the distances:

```console runnable
$ cat > try.ts <<'EOF'
import { createIndex, ask, redis } from './semcache.ts'

await createIndex()
const questions = [
  'How do I reset my password?',
  'I forgot my password, how can I reset it?',
  'how to change my password',
  'What are your opening hours?',
  'When are you open?',
  'How do I reset my router?',
  'Can I get a refund for a damaged item?',
  'My parcel arrived broken, do I get my money back?',
]
for (const q of questions) {
  const r = await ask('shop', q, 0.25)
  const where = r.hit ? `HIT  from "${r.cachedQuestion}"` : 'miss'
  console.log(`${r.distance === Infinity ? '  -  ' : r.distance.toFixed(3)} ${where.padEnd(48)} ${String(r.ms).padStart(5)} ms  ${q}`)
}
await redis.close()
EOF

$ node try.ts
  -   miss                                              1623 ms  How do I reset my password?
0.068 HIT  from "How do I reset my password?"             11 ms  I forgot my password, how can I reset it?
0.140 HIT  from "How do I reset my password?"              7 ms  how to change my password
0.906 miss                                              1516 ms  What are your opening hours?
0.284 miss                                              1523 ms  When are you open?
0.492 miss                                              1539 ms  How do I reset my router?
0.800 miss                                              1562 ms  Can I get a refund for a damaged item?
0.357 miss                                              1676 ms  My parcel arrived broken, do I get my money back?
```

Hits cost a few milliseconds instead of 1.5 seconds. The distances are the real lesson:

- The two paraphrases of the password question landed at 0.07 and 0.14, well inside the threshold.
- "When are you open?" landed at 0.28 from the opening-hours question, just outside 0.25: a miss that should have been a hit.
- "How do I reset my router?" shares most of its words with the password question, yet sits at 0.49. The model sees that routers and passwords differ, and the threshold kept it from getting the password answer.
- The refund pair, the same intent in quite different words, sits at 0.36.

Reading these, a threshold of 0.3 would also have caught the opening hours, and still refused the router question at 0.49; the refund pair at 0.36 is close to the line either way. A threshold is a trade-off measured, not guessed: collect pairs that should match and pairs that must not, look at their distances, and set the threshold between them, accepting some misses to avoid wrong answers. A wrong cached answer is usually much worse than a slow right one.

## Scoping and expiry

```console runnable
$ cat > scope.ts <<'EOF'
import { ask, redis } from './semcache.ts'

const r = await ask('bank', 'How do I reset my password?', 0.25)
console.log('bank tenant:', r.hit ? 'HIT' : 'miss', `${r.ms} ms`)
const again = await ask('bank', 'I forgot my password, how can I reset it?', 0.25)
console.log('bank tenant again:', again.hit ? 'HIT' : 'miss', `${again.ms} ms`)
await redis.close()
EOF

$ node scope.ts
bank tenant: miss 1533 ms
bank tenant again: HIT 23 ms

$ redis-cli --scan --pattern 'semcache:*' | wc -l
7

$ redis-cli TTL $(redis-cli --scan --pattern 'semcache:bank:*' | head -1)
(integer) 3600

$ tsc -p . && echo types ok
types ok
```

The `bank` tenant's identical question missed: the `@tenant:{bank}` pre-filter keeps one customer's cached answers away from another's, which matters when answers depend on the customer's data or policies. Every entry expires after an hour, so answers based on information that changes, such as prices or opening hours, do not live forever. When the underlying information changes sooner, the entries can be deleted by tenant.

Redis also offers a managed semantic cache service, LangCache, and the Python library RedisVL has a `SemanticCache` class; both are this pattern packaged.

```mistakes
- **Choosing a threshold without measuring.** Collect pairs that should and should not match, and look at their distances.
- **A cache shared by all customers.** One customer's answer can leak into another's; filter by tenant.
- **No TTL on cached answers.** Answers built on changing facts go stale forever.
- **Comparing vectors from different models.** The cache and the queries must use the same model, or distances are meaningless.
```

## Practice

```quiz
id: sc-why
question: What does a semantic cache match that an exact-text cache misses?
options:
  - Identical questions
  - text: Different wordings of the same question
    correct: true
  - Questions in other databases
  - Misspelled keys
explain: It compares embeddings, not strings.
```

```quiz
id: sc-threshold
question: What happens if the distance threshold is set too loose?
options:
  - More misses
  - text: Different questions get cached answers that do not fit them
    correct: true
  - The cache stops working
  - Embeddings fail
explain: Too tight gives misses; too loose gives wrong answers.
```

```quiz
id: sc-router
question: Why did "How do I reset my router?" not get the password answer?
options:
  - It was in another tenant
  - text: Its distance from the password question was above the threshold
    correct: true
  - The cache was empty
  - KNN returned nothing
explain: Shared words do not mean shared meaning.
```

```quiz
id: sc-tenant
question: How does the cache keep tenants' answers apart?
options:
  - A separate Redis per tenant
  - text: A tag pre-filter on the KNN query, @tenant:{...}
    correct: true
  - Different thresholds
  - Different models
explain: The KNN runs only over that tenant's entries.
```

```task
id: sc-ttl
title: Expire a tenant's answers
goal: |
  The prices of the tenant `acme` changed, so its cached answers must go. The hashes `semcache:acme:1`, `semcache:acme:2` and `semcache:globex:1` are cache entries. Delete every `semcache:acme:*` entry, leaving the other tenant's entry alone.
setup: |
  redis-cli DEL semcache:acme:1 semcache:acme:2 semcache:globex:1 >/dev/null
  redis-cli HSET semcache:acme:1 tenant acme question q1 answer a1 >/dev/null
  redis-cli HSET semcache:acme:2 tenant acme question q2 answer a2 >/dev/null
  redis-cli HSET semcache:globex:1 tenant globex question q3 answer a3 >/dev/null
hints:
  - "`redis-cli --scan --pattern 'semcache:acme:*' | xargs -r redis-cli DEL`"
checks:
  - name: the acme entries are gone
    run: redis-cli EXISTS semcache:acme:1 semcache:acme:2
    expect: "0"
  - name: the other tenant's entry stays
    run: redis-cli HGET semcache:globex:1 answer
    expect: a3
solution: |
  redis-cli --scan --pattern 'semcache:acme:*' | xargs -r redis-cli DEL
```
