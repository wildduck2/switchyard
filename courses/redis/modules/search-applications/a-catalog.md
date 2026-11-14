---
id: a-catalog
title: A product search API
summary: "Build the search behind a shop's search box on the lab's JSON catalog: an index over the documents, a query builder that escapes user input instead of passing it into the query language, filters and sorting, a fuzzy retry for typos, brand facets from FT.AGGREGATE, and prefix suggestions, served from a Node HTTP endpoint."
minutes: 45
objectives:
  - Index the JSON catalog for full text, tags and numeric ranges
  - Build queries from user input safely, escaping it rather than concatenating it
  - Add filters, sorting and paging, and retry with fuzzy matching when nothing matches
  - Compute facet counts for the same query with `FT.AGGREGATE`
  - Serve search and suggestions from an HTTP endpoint
sources:
  - title: "Index and query JSON with node-redis"
    url: https://redis.io/docs/latest/develop/clients/nodejs/queryjson/
  - title: "Query syntax"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/query_syntax/
---

## Setup

```console runnable
$ mkdir -p ~/app/search && cd ~/app/search && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json

$ redis-cli JSON.GET catalog:1
"{\"name\":\"Tyrell quiet ergonomic chair\",\"category\":\"office\",\"brand\":\"Tyrell\",\"color\":\"red\",\"price\":891.33,\"rating\":4,\"stock\":3,\"description\":\"A quiet red ergonomic chair from Tyrell, made for everyday use.\",\"tags\":[\"office\",\"quiet\",\"red\"],\"specs\":{\"weight_kg\":12.8,\"warranty_years\":5}}"
```

The lab's 500 `catalog:` documents are JSON ([[json]]) products. The search modules taught the query engine command by command; this lesson builds the application around it.

## The index

```console runnable
$ cat > catalog.ts <<'EOF'
import { createClient, SCHEMA_FIELD_TYPE } from 'redis'

export const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

export const INDEX = 'app:catalog'

export async function createIndex(): Promise<void> {
  await redis.ft.dropIndex(INDEX).catch(() => {})
  await redis.ft.create(INDEX, {
    '$.name': { type: SCHEMA_FIELD_TYPE.TEXT, AS: 'name', WEIGHT: 2 },
    '$.description': { type: SCHEMA_FIELD_TYPE.TEXT, AS: 'description' },
    '$.category': { type: SCHEMA_FIELD_TYPE.TAG, AS: 'category' },
    '$.brand': { type: SCHEMA_FIELD_TYPE.TAG, AS: 'brand' },
    '$.price': { type: SCHEMA_FIELD_TYPE.NUMERIC, AS: 'price', SORTABLE: true },
    '$.rating': { type: SCHEMA_FIELD_TYPE.NUMERIC, AS: 'rating', SORTABLE: true },
  }, { ON: 'JSON', PREFIX: 'catalog:' })
  while ((await redis.ft.info(INDEX)).percent_indexed < 1) await new Promise((resolve) => setTimeout(resolve, 100))
}

const words = (text: string) => text.toLowerCase().split(/[^a-z0-9]+/).filter((w) => w.length > 1)
const tag = (value: string) => value.replace(/[^A-Za-z0-9]/g, (c) => `\\${c}`)

export type Search = { q?: string, category?: string, maxPrice?: number, sort?: 'price' | 'rating', page?: number }

export function buildQuery(s: Search, fuzzy = false): string {
  const parts = words(s.q ?? '').map((w) => (fuzzy && w.length > 3 ? `%${w}%` : w))
  if (s.category) parts.push(`@category:{${tag(s.category)}}`)
  if (s.maxPrice !== undefined) parts.push(`@price:[0 ${Number(s.maxPrice)}]`)
  return parts.length > 0 ? parts.join(' ') : '*'
}

export async function search(s: Search) {
  const options = {
    RETURN: ['name', 'brand', 'price', 'rating'],
    LIMIT: { from: ((s.page ?? 1) - 1) * 5, size: 5 },
    ...(s.sort ? { SORTBY: { BY: s.sort, DIRECTION: s.sort === 'price' ? 'ASC' : 'DESC' } as const } : {}),
    DIALECT: 2,
  }
  let query = buildQuery(s)
  let result = await redis.ft.search(INDEX, query, options)
  if (result.total === 0 && s.q) {
    query = buildQuery(s, true)
    result = await redis.ft.search(INDEX, query, options)
  }
  const facets = await redis.ft.aggregate(INDEX, query, {
    STEPS: [
      { type: 'GROUPBY', properties: '@brand', REDUCE: { type: 'COUNT', AS: 'n' } },
      { type: 'SORTBY', BY: { BY: '@n', DIRECTION: 'DESC' } },
      { type: 'LIMIT', from: 0, size: 3 },
    ],
    DIALECT: 2,
  })
  return {
    query,
    total: result.total,
    results: result.documents.map((d) => ({ id: d.id, name: String(d.value.name), brand: String(d.value.brand), price: Number(d.value.price), rating: Number(d.value.rating) })),
    brands: facets.results.map((r) => `${r.brand}:${r.n}`),
  }
}
EOF
```

The parts that matter:

- **`words`** reduces the user's text to plain lowercase words. Characters such as `@ | ( ) - ~ *` mean something in the query language; passed through, a search for `chair) | (@price:[0 1]` would rewrite the query. Here they become word breaks.
- **`tag`** escapes every non-alphanumeric character in a tag value, so `home & garden` cannot break out of its `{ }`.
- **The numeric bound** goes through `Number()`, so only a number reaches the query.
- **The fuzzy retry.** If the words match nothing, the search runs again with `%word%`, which allows one typo in each word longer than three letters ([[search-queries]]). Exact matches come first when they exist; fuzzy matching only rescues empty results.
- **Facets.** The same query goes to `FT.AGGREGATE` ([[aggregations]]), grouped by brand and counted, for the "filter by brand" sidebar.

## Trying it

```console runnable
$ cat > try.ts <<'EOF'
import { createIndex, search, redis } from './catalog.ts'

await createIndex()
const show = async (label: string, s: Parameters<typeof search>[0]) => {
  const r = await search(s)
  console.log(`${label}: query=${JSON.stringify(r.query)} total=${r.total} brands=${r.brands.join(',')}`)
  for (const d of r.results.slice(0, 3)) console.log(`   ${d.id} ${d.name} ${d.price} (${d.rating})`)
}
await show('chair', { q: 'chair' })
await show('cheap office lamps', { q: 'lamp', category: 'office', maxPrice: 300, sort: 'price' })
await show('typo', { q: 'ergonomic chiar' })
await show('injection', { q: 'chair) | (@price:[0 1]' })
await redis.close()
EOF

$ node try.ts
chair: query="chair" total=19 brands=Umbrella:5,Globex:4,Tyrell:4
   catalog:393 Umbrella premium ergonomic chair 609.64 (4.2)
   catalog:416 Globex compact ergonomic chair 1597.03 (3.6)
   catalog:1 Tyrell quiet ergonomic chair 891.33 (4)
cheap office lamps: query="lamp @category:{office} @price:[0 300]" total=3 brands=Umbrella:1,Tyrell:1,Wayne:1
   catalog:455 Tyrell lightweight desk lamp 260.56 (3.9)
   catalog:472 Wayne compact desk lamp 278.86 (2.5)
   catalog:224 Umbrella budget desk lamp 293.03 (2.7)
typo: query="%ergonomic% %chiar%" total=0 brands=
injection: query="%chair% %price%" total=0 brands=
```

The first two behave as a shop expects: 19 chairs, then the office lamps under 300 sorted by price, each with brand counts for a sidebar. The other two show the edges:

- **The typo** found nothing even in fuzzy mode: `chiar` is two edits from `chair`, a swap of two letters counting as two, and `%…%` allows one. `%%chiar%%` allows two, at the cost of looser matches elsewhere; many shops add a spelling suggestion instead, with `FT.SPELLCHECK`.
- **The injection** was defused: the special characters became word breaks, the one-character words were dropped, and `chair price` matched nothing, even in the fuzzy retry. Nothing in the user's text reached the query language, and an empty result is the right outcome.

## An HTTP endpoint

```console runnable
$ cat > server.ts <<'EOF'
import { createServer } from 'node:http'
import { writeFileSync } from 'node:fs'
import { createIndex, search, redis } from './catalog.ts'

await createIndex()
const server = createServer(async (req, res) => {
  const url = new URL(req.url ?? '/', 'http://localhost')
  res.setHeader('Content-Type', 'application/json')
  if (url.pathname === '/search') {
    const p = url.searchParams
    const body = await search({
      q: p.get('q') ?? undefined,
      category: p.get('category') ?? undefined,
      maxPrice: p.has('max') ? Number(p.get('max')) : undefined,
      sort: p.get('sort') === 'price' ? 'price' : p.get('sort') === 'rating' ? 'rating' : undefined,
      page: Number(p.get('page') ?? 1),
    })
    return res.end(JSON.stringify(body))
  }
  if (url.pathname === '/suggest') {
    const prefix = (url.searchParams.get('prefix') ?? '').toLowerCase().replace(/[^a-z0-9]/g, '')
    if (prefix.length < 2) return res.end('[]')
    const r = await redis.ft.search('app:catalog', `@name:${prefix}*`, { RETURN: ['name'], LIMIT: { from: 0, size: 5 }, DIALECT: 2 })
    return res.end(JSON.stringify([...new Set(r.documents.map((d) => d.value.name))]))
  }
  res.statusCode = 404
  res.end('{}')
})
server.listen(3002, () => writeFileSync('server.pid', String(process.pid)))
EOF

$ (node server.ts > server.log 2>&1 &); until curl -s -o /dev/null localhost:3002/suggest; do sleep 0.1; done

$ curl -s 'localhost:3002/search?q=desk&category=office&sort=rating' | jq -c '{total, brands, top: .results[0]}'
{"total":28,"brands":["Initech:9","Acme:4","Wayne:4"],"top":{"id":"catalog:60","name":"Initech adjustable desk lamp","brand":"Initech","price":487.57,"rating":4.8}}

$ curl -s 'localhost:3002/search?q=dask' | jq -c '{query, total}'
{"query":"%dask%","total":28}

$ curl -s 'localhost:3002/suggest?prefix=ergo' | jq -c .
["Umbrella premium ergonomic chair","Globex compact ergonomic chair","Tyrell quiet ergonomic chair","Acme waterproof ergonomic chair","Initech classic ergonomic chair"]

$ kill $(cat server.pid)

$ tsc -p . && echo types ok
types ok
```

`dask`, one letter off `desk`, matched nothing exactly and 28 products through the fuzzy retry, the same 28 that `desk` finds. Suggestions match the start of a word in the name with a prefix query, `@name:ergo*`, as the user types; the search-features module showed `FT.SUGADD` dictionaries for ranked completions. Fields come back from `RETURN` as strings, so `search` converts `price` and `rating` to numbers before they reach the client.

```mistakes
- **Concatenating user text into the query.** Query syntax in the input changes the query; reduce it to words and escape tag values.
- **Fuzzy matching every search.** It is slower and returns worse matches; use it only to rescue empty results.
- **Computing facets with a second, different query.** Use the same query string in FT.AGGREGATE, or the counts will not match the results.
- **Searching before the index has finished its first scan.** Wait for percent_indexed to reach 1.
```

## Practice

```quiz
id: ac-escape
question: Why does the query builder reduce user text to plain words?
options:
  - To speed up the search
  - text: So characters with meaning in the query language cannot change the query
    correct: true
  - Redis rejects punctuation
  - To lowercase it
explain: The same reason SQL uses parameters.
```

```quiz
id: ac-fuzzy
question: How many typos does %word% allow in a word?
options:
  - None
  - text: One
    correct: true
  - Two
  - Any number
explain: "%%word%% allows two; swapped letters count as two."
```

```quiz
id: ac-facets
question: Where do the brand counts come from?
options:
  - A separate hash per brand
  - text: FT.AGGREGATE with the same query, GROUPBY @brand and REDUCE COUNT
    correct: true
  - FT.INFO
  - TAGVALS
explain: Same query, so the counts match the results.
```

```quiz
id: ac-suggest
question: What does the query @name:ergo* match?
options:
  - Names equal to ergo
  - text: Names with a word that starts with ergo
    correct: true
  - Names ending in ergo
  - Any name
explain: A prefix query.
```

```task
id: ac-tag
title: Escape a tag
goal: |
  The documents `shop:a` and `shop:b` are JSON products whose `category` is `home & garden` and `home`. An index `app:shop` covers them with `category` as a TAG. With `redis-cli`, search the index for products whose category is exactly `home & garden`, returning no content, and save the output to `/home/learner/lab/tag.txt`.
setup: |
  mkdir -p /home/learner/lab
  chown learner:learner /home/learner/lab
  rm -f /home/learner/lab/tag.txt
  redis-cli FT.DROPINDEX app:shop >/dev/null 2>&1 || true
  redis-cli DEL shop:a shop:b >/dev/null
  redis-cli JSON.SET shop:a '$' '{"name":"Rake","category":"home & garden"}' >/dev/null
  redis-cli JSON.SET shop:b '$' '{"name":"Lamp","category":"home"}' >/dev/null
  redis-cli FT.CREATE app:shop ON JSON PREFIX 1 shop: SCHEMA '$.category' AS category TAG >/dev/null
  i=0; until [ "$(redis-cli FT.INFO app:shop | grep -A1 -x percent_indexed | tail -1)" = 1 ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "Spaces and `&` must be escaped with a backslash inside the braces: `home\\ \\&\\ garden`."
  - "`redis-cli FT.SEARCH app:shop '@category:{home\\ \\&\\ garden}' NOCONTENT DIALECT 2 > ~/lab/tag.txt`"
checks:
  - name: only the matching product
    run: cat /home/learner/lab/tag.txt
    expect: |
      1
      shop:a
solution: |
  redis-cli FT.SEARCH app:shop '@category:{home\ \&\ garden}' NOCONTENT DIALECT 2 > ~/lab/tag.txt
  cat ~/lab/tag.txt
```
