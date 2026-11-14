---
id: rag-retrieval
title: Retrieval for RAG, recommendations and memory
summary: "Build the retrieval half of retrieval-augmented generation on the lab's 2,000 embedded articles: embed a question, find the closest passages with a filtered KNN query, and assemble the prompt a language model would answer from. Reuse the same index for 'more like this' and profile-based recommendations, and keep per-user memories an assistant can recall."
minutes: 45
objectives:
  - Explain retrieval-augmented generation and which part Redis does
  - Retrieve passages for a question with KNN, with and without a metadata pre-filter
  - Compare semantic retrieval with keyword search on the same question
  - Assemble a grounded prompt with numbered sources
  - Recommend similar items from one item's vector and from a user's averaged profile
  - Store and recall per-user memories for an assistant
sources:
  - title: "RAG with Redis"
    url: https://redis.io/docs/latest/develop/get-started/rag/
  - title: "Recommendation engine with Redis"
    url: https://redis.io/docs/latest/develop/use-cases/recommendation-engine/
  - title: "Memory layer with Redis"
    url: https://redis.io/docs/latest/develop/use-cases/memory-layer/
---

## Setup

The same embedder as in the semantic cache lesson, and an index over the lab's `doc:` articles, hashes with a title, body, topic, year and a 384-dimension embedding of the title and body:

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

$ cat > docs.ts <<'EOF'
import { createClient, SCHEMA_FIELD_TYPE, SCHEMA_VECTOR_FIELD_ALGORITHM } from 'redis'

export const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

export const INDEX = 'app:docs'
export type Passage = { id: string, title: string, topic: string, dist: number }

export async function ensureIndex(): Promise<void> {
  await redis.ft.dropIndex(INDEX).catch(() => {})
  await redis.ft.create(INDEX, {
    title: SCHEMA_FIELD_TYPE.TEXT,
    body: SCHEMA_FIELD_TYPE.TEXT,
    topic: SCHEMA_FIELD_TYPE.TAG,
    year: { type: SCHEMA_FIELD_TYPE.NUMERIC, SORTABLE: true },
    embedding: { type: SCHEMA_FIELD_TYPE.VECTOR, ALGORITHM: SCHEMA_VECTOR_FIELD_ALGORITHM.HNSW, TYPE: 'FLOAT32', DIM: 384, DISTANCE_METRIC: 'COSINE' },
  }, { ON: 'HASH', PREFIX: 'doc:' })
  while ((await redis.ft.info(INDEX)).percent_indexed < 1) await new Promise((resolve) => setTimeout(resolve, 100))
}

export async function nearest(vector: Buffer, k: number, filter = '*'): Promise<Passage[]> {
  const r = await redis.ft.search(INDEX, `(${filter})=>[KNN ${k} @embedding $vec AS dist]`, {
    PARAMS: { vec: vector },
    RETURN: ['title', 'topic', 'dist'],
    SORTBY: 'dist',
    DIALECT: 2,
  })
  return r.documents.map((d) => ({ id: d.id, title: String(d.value.title), topic: String(d.value.topic), dist: Number(d.value.dist) }))
}
EOF
```

`nearest` runs a KNN query ([[vector-search]]), optionally restricted by a pre-filter such as `@topic:{cooking}`, and returns the closest articles, nearest first.

## Retrieval-augmented generation

A language model knows only what it was trained on. Asked about your product manual or last week's support tickets, it guesses. **Retrieval-augmented generation**, RAG, fixes that in two steps: **retrieve** the passages most relevant to the question from your own data, then **generate** an answer with those passages placed in the prompt and the instruction to use them. Redis does the first step; the model call is outside this course.

```console runnable
$ cat > rag.ts <<'EOF'
import { embed } from './embedder.ts'
import { ensureIndex, nearest, redis, INDEX } from './docs.ts'

await ensureIndex()
const question = 'something quick to cook with noodles after work'

const keyword = await redis.ft.search(INDEX, 'noodles after work', { RETURN: ['title'], DIALECT: 2 })
console.log('keyword search:', keyword.total, 'results')

const passages = await nearest(await embed(question), 3)
console.log('vector search:')
for (const p of passages) console.log(`  ${p.dist.toFixed(3)} ${p.id} [${p.topic}] ${p.title}`)

const sources = await Promise.all(passages.map((p) => redis.hGet(p.id, 'body')))
const prompt = [
  'Answer the question using only the sources below. Cite them by number. If they do not contain the answer, say so.',
  ...passages.map((p, i) => `[${i + 1}] ${p.title}: ${sources[i]?.slice(0, 120)}...`),
  `Question: ${question}`,
].join('\n')
console.log('\nprompt for the model:\n' + prompt)
await redis.close()
EOF

$ node rag.ts
keyword search: 0 results
vector search:
  0.632 doc:1457 [cooking] How to ferment fresh pasta without an oven
  0.637 doc:665 [cooking] How to ferment fresh pasta without an oven
  0.639 doc:1113 [cooking] How to ferment fresh pasta without an oven

prompt for the model:
Answer the question using only the sources below. Cite them by number. If they do not contain the answer, say so.
[1] How to ferment fresh pasta without an oven: How to ferment fresh pasta without an oven. This guide covers the tools you need, the common mistakes, and a step by ste...
[2] How to ferment fresh pasta without an oven: How to ferment fresh pasta without an oven. This guide covers the tools you need, the common mistakes, and a step by ste...
[3] How to ferment fresh pasta without an oven: How to ferment fresh pasta without an oven. This guide covers the tools you need, the common mistakes, and a step by ste...
Question: something quick to cook with noodles after work
```

The keyword search found nothing: no article contains "noodles" or "after work". The vector search found fresh pasta that needs no oven, the closest the collection has to what the question means. The prompt numbers the sources so the model can cite them, and tells it to say so when they do not cover the question, which reduces made-up answers. Production systems split long documents into chunks of a few hundred words before embedding, so each retrieved passage is focused; the lab's articles are short enough to embed whole.

Retrieval often should be narrowed by metadata the question implies, such as a product, a language or a date. A pre-filter does that inside the same query:

```console runnable
$ cat > filtered.ts <<'EOF'
import { embed } from './embedder.ts'
import { nearest, redis } from './docs.ts'

const v = await embed('how to get started')
for (const topic of ['gardening', 'finance']) {
  console.log(topic + ':')
  for (const p of await nearest(v, 2, `@topic:{${topic}} @year:[2024 +inf]`)) console.log(`  ${p.dist.toFixed(3)} ${p.id} ${p.title}`)
}
await redis.close()
EOF

$ node filtered.ts
gardening:
  0.812 doc:1283 How to grow seedlings from seed
  0.827 doc:931 How to plant seedlings without chemicals
finance:
  0.687 doc:1896 How to plan index funds on a low income
  0.687 doc:512 How to plan index funds on a low income
```

The same vague question, "how to get started", retrieved starting-out articles within each topic, growing seedlings and index funds on a low income, from recent years only. The filter runs before the KNN, so the k results all satisfy it ([[vector-search]] covers pre-filtering and its cost).

## Recommendations

The same index recommends. **More like this** uses an item's own vector as the query and skips the item itself. A **profile** for a user is the average of the vectors of what they read, normalised, so their recommendations reflect all of it:

```console runnable
$ cat > recommend.ts <<'EOF'
import { RESP_TYPES } from 'redis'
import { nearest, redis } from './docs.ts'

const raw = redis.withTypeMapping({ [RESP_TYPES.BLOB_STRING]: Buffer })
const vectorOf = async (id: string) => new Float32Array(new Uint8Array((await raw.hGet(id, 'embedding')) as unknown as Buffer).buffer)

const like = (await nearest(Buffer.from((await vectorOf('doc:9')).buffer), 4)).filter((p) => p.id !== 'doc:9')
console.log('more like doc:9:')
for (const p of like) console.log(`  ${p.dist.toFixed(3)} ${p.id} [${p.topic}] ${p.title}`)

const read = ['doc:9', 'doc:1283', 'doc:1560']
const vectors = await Promise.all(read.map(vectorOf))
const profile = new Float32Array(384)
for (const v of vectors) v.forEach((x, i) => (profile[i] += x / vectors.length))
const norm = Math.hypot(...profile)
profile.forEach((x, i) => (profile[i] = x / norm))
const picks = (await nearest(Buffer.from(profile.buffer), 8)).filter((p) => !read.includes(p.id)).slice(0, 4)
console.log('for a reader of', read.join(', ') + ':')
for (const p of picks) console.log(`  ${p.dist.toFixed(3)} ${p.id} [${p.topic}] ${p.title}`)
await redis.close()
EOF

$ node recommend.ts
more like doc:9:
  0.005 doc:897 [cooking] How to bake fresh pasta for a weeknight dinner
  0.093 doc:401 [cooking] How to ferment fresh pasta for a weeknight dinner
  0.094 doc:1729 [cooking] How to ferment fresh pasta for a weeknight dinner
for a reader of doc:9, doc:1283, doc:1560:
  0.276 doc:1705 [cooking] How to season fresh pasta for a weeknight dinner
  0.277 doc:897 [cooking] How to bake fresh pasta for a weeknight dinner
  0.285 doc:249 [cooking] How to season fresh pasta for a weeknight dinner
  0.294 doc:1401 [cooking] How to ferment fresh pasta for a weeknight dinner
```

"More like this" stays close to the pasta article. The profile of someone who read about pasta, seedlings and index funds came out all cooking: an average of very different vectors lands nearest whichever region of the space is most crowded, here the many near-identical fresh pasta articles, and the seedlings and the index funds are lost. That is why recommenders usually query per interest, the nearest few to each item read, and mix the lists, and blend in popularity, recency and what the user already saw. The nearest-neighbour step is still this query.

## Memory for an assistant

A chat assistant that remembers users between conversations stores **memories**, short facts extracted from conversations, each with its embedding and its user. When the user writes, the assistant recalls the memories closest to the new message, for that user only, and adds them to the prompt:

```console runnable
$ cat > memory.ts <<'EOF'
import { SCHEMA_FIELD_TYPE, SCHEMA_VECTOR_FIELD_ALGORITHM } from 'redis'
import { embed } from './embedder.ts'
import { redis } from './docs.ts'

await redis.ft.dropIndex('app:memory', { DD: true }).catch(() => {})
await redis.ft.create('app:memory', {
  user: SCHEMA_FIELD_TYPE.TAG,
  embedding: { type: SCHEMA_FIELD_TYPE.VECTOR, ALGORITHM: SCHEMA_VECTOR_FIELD_ALGORITHM.FLAT, TYPE: 'FLOAT32', DIM: 384, DISTANCE_METRIC: 'COSINE' },
}, { ON: 'HASH', PREFIX: 'memory:' })

const remember = async (user: string, text: string) => {
  const id = await redis.incr('memory:seq')
  await redis.hSet(`memory:${user}:${id}`, { user, text, embedding: await embed(text) })
}
await remember('ana', 'Ana is vegetarian')
await remember('ana', 'Ana lives in Lisbon')
await remember('ana', 'Ana is learning to play the cello')
await remember('bo', 'Bo is allergic to peanuts')

const recall = async (user: string, message: string) => {
  const r = await redis.ft.search('app:memory', `(@user:{${user}})=>[KNN 2 @embedding $vec AS dist]`, {
    PARAMS: { vec: await embed(message) }, RETURN: ['text', 'dist'], SORTBY: 'dist', DIALECT: 2,
  })
  return r.documents.map((d) => `${Number(d.value.dist).toFixed(3)} ${d.value.text}`)
}
console.log('ana asks for a dinner idea:', await recall('ana', 'Any ideas for dinner tonight?'))
console.log('bo asks the same:', await recall('bo', 'Any ideas for dinner tonight?'))
await redis.close()
EOF

$ node memory.ts
ana asks for a dinner idea: [
  '0.905 Ana is vegetarian',
  '0.969 Ana is learning to play the cello'
]
bo asks the same: [ '0.934 Bo is allergic to peanuts' ]

$ tsc -p . && echo types ok
types ok
```

For a dinner question, Ana's assistant recalled first that she is vegetarian; Bo's recalled only his own allergy, because the `@user:{...}` filter keeps memories private to their user. The distances are large, near 0.9, because a short fact and a question are different kinds of text; what matters is the order, and a prompt would include just the top one or two. With a few hundred memories per user, the `FLAT` index's exact search is fast enough and needs no tuning. Memory layers in production also decide what is worth remembering, update facts that change, and expire old ones.

```mistakes
- **Keyword search for questions in natural language.** Users' words rarely match the documents'; retrieve by meaning, or combine both.
- **Embedding whole long documents.** One vector blurs many topics; chunk them.
- **A prompt without numbered sources and an "I don't know" instruction.** The model cannot cite, and fills gaps by guessing.
- **Memories without a user filter.** One user's facts surface in another's conversation.
```

## Practice

```quiz
id: rr-rag
question: In retrieval-augmented generation, what does Redis do?
options:
  - Generates the answer
  - text: Retrieves the passages most relevant to the question, which go into the model's prompt
    correct: true
  - Trains the model
  - Stores the model
explain: Retrieve, then generate.
```

```quiz
id: rr-keyword
question: Why did the keyword search find nothing for the noodles question?
options:
  - The index was not ready
  - text: No article contains those words, though some match the meaning
    correct: true
  - Keyword search needs DIALECT 3
  - The vectors were missing
explain: Vector search matches meaning.
```

```quiz
id: rr-profile
question: How is a user's profile vector built in the lesson?
options:
  - From their name
  - text: The normalised average of the vectors of the articles they read
    correct: true
  - The vector of their last article
  - A random vector
explain: It blends all their interests.
```

```quiz
id: rr-memory
question: What keeps Ana's memories out of Bo's conversations?
options:
  - Separate Redis databases
  - text: The @user tag pre-filter on the KNN query
    correct: true
  - Different embedding models
  - A distance threshold
explain: KNN runs only over that user's memories.
```

```task
id: rr-filter
title: A filtered retrieval
goal: |
  Using the index `app:docs` from this lesson (it is created for you if missing), find the 3 `travel` articles from 2023 or later whose embeddings are nearest to that of `doc:42`, and save their ids, nearest first, one per line, to `/home/learner/lab/near.txt`. Use `redis-cli` and a KNN query with a pre-filter; `doc:42`'s own vector can be passed as a parameter with `-x`.
setup: |
  mkdir -p /home/learner/lab
  chown learner:learner /home/learner/lab
  rm -f /home/learner/lab/near.txt
  if ! redis-cli FT._LIST | grep -qx app:docs; then
    redis-cli FT.CREATE app:docs ON HASH PREFIX 1 doc: SCHEMA title TEXT body TEXT topic TAG year NUMERIC SORTABLE embedding VECTOR HNSW 6 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE >/dev/null
  fi
  i=0; until [ "$(redis-cli FT.INFO app:docs | grep -A1 -x percent_indexed | tail -1)" = 1 ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`redis-cli --raw HGET doc:42 embedding | head -c 1536 | redis-cli -x FT.SEARCH app:docs '(@topic:{travel} @year:[2023 +inf])=>[KNN 3 @embedding $vec AS dist]' SORTBY dist NOCONTENT DIALECT 2 PARAMS 2 vec` sends the vector as the last argument."
  - "The output starts with the total; keep the ids with `tail -n +2`."
checks:
  - name: the nearest travel articles
    run: e=$(redis-cli --raw HGET doc:42 embedding | head -c 1536 | redis-cli -x FT.SEARCH app:docs '(@topic:{travel} @year:[2023 +inf])=>[KNN 3 @embedding $vec AS dist]' SORTBY dist NOCONTENT DIALECT 2 PARAMS 2 vec | tail -n +2); test -n "$e" && test "$e" = "$(cat /home/learner/lab/near.txt)" && echo match
    expect: match
  - name: three travel articles from 2023 on
    run: for id in $(cat /home/learner/lab/near.txt); do redis-cli HGET $id topic; done | sort -u; for id in $(cat /home/learner/lab/near.txt); do [ "$(redis-cli HGET $id year)" -ge 2023 ] && echo recent; done | wc -l
    expect: |
      travel
      3
solution: |
  redis-cli --raw HGET doc:42 embedding | head -c 1536 | redis-cli -x FT.SEARCH app:docs '(@topic:{travel} @year:[2023 +inf])=>[KNN 3 @embedding $vec AS dist]' SORTBY dist NOCONTENT DIALECT 2 PARAMS 2 vec | tail -n +2 > ~/lab/near.txt
  cat ~/lab/near.txt
```
