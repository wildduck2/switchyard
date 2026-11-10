---
id: map-and-set
title: Map and Set
summary: "A plain object is a poor collection: its keys are only strings, it carries an inherited prototype, and asking its size takes a second step. `Map` and `Set` are the real collections — `Map` keeps key/value pairs with keys of any type, `Set` keeps unique values, and both remember insertion order and report their size directly. This lesson builds each one, reads the generic type parameters the compiler gives them, and shows the one type detail everyone trips on: `Map.get` returns the value *or* `undefined`, every time."
minutes: 25
objectives:
  - "Create a `Map` and use `set`, `get`, `has`, `delete` and `size`"
  - "Read the value-or-`undefined` type that `get` returns, and why it is honest"
  - "Build a `Set` of unique values and dedupe an array with one"
  - "Read the generic type parameters the compiler infers for a `Map` or `Set`"
  - "Iterate a `Map` or `Set`, which both keep insertion order"
sources:
  - title: "MDN: Map"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Map
  - title: "MDN: Set"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Set
resources:
  - title: "MDN: Keyed collections"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Keyed_collections
    kind: docs
    note: "The runtime guide to Map and Set — why they exist alongside plain objects, and the full method list. This lesson is TypeScript's view of the same two objects."
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: reference
    note: "`Map<K, V>` and `Set<T>` are generic types — they take the key and value types as parameters. The full story of that `<...>` syntax is the module [[generics]]; here you only read the types the compiler fills in."
---

## Why not just an object?

Beginners reach for a plain object as a lookup table — `const scores = { ada: 90 }` — and it works until it doesn't. A plain object's keys can only be strings and symbols, so you cannot key by a number or an object. It inherits properties from its prototype, so `scores["toString"]` is a function you never put there. And it has no `size`; you count keys with `Object.keys(obj).length`. For a real collection, JavaScript gives you two purpose-built types, and TypeScript types both precisely.

`Map` is a collection of key/value pairs where the key can be *any* type. `Set` is a collection of unique values. Both remember the order you inserted things, and both tell you their size directly.

## Map: a keyed collection

Create a `Map<K, V>` — the key type, then the value type — and fill it with `set`:

```console runnable
$ mkdir -p ~/lab/the-standard-library/collections

$ cd ~/lab/the-standard-library/collections

$ cat > scores.ts <<'EOF'
const scores = new Map<string, number>()
scores.set("ada", 90)
scores.set("linus", 85)
console.log(scores.get("ada"))
console.log(scores.has("linus"))
console.log(scores.size)
console.log(scores)
EOF

$ node scores.ts
90
true
2
Map(2) { 'ada' => 90, 'linus' => 85 }
```

`set(key, value)` adds or overwrites a pair, `get(key)` reads one back, `has(key)` tests for a key without reading it, and `size` is a property, not a method — no parentheses. When Node prints a `Map`, it shows the count and the pairs with a `=>` between each key and value, in the order you inserted them.

The angle brackets `<string, number>` are the key and value types. You rarely have to write them: if you pass initial pairs to the constructor, the compiler reads the types off them. Emit a declaration file and see:

```console runnable
$ cat > prices.ts <<'EOF'
const prices = new Map([["pen", 2], ["mug", 9]])
EOF

$ tsc --declaration --emitDeclarationOnly prices.ts

$ cat prices.d.ts
declare const prices: Map<string, number>;
```

The compiler saw `[["pen", 2], ...]` — an array of `[string, number]` pairs — and inferred `Map<string, number>` on its own. You only write the type parameters yourself when you start from an empty `Map`, which has nothing to infer from.

## The honest `undefined` on `get`

Here is the type detail that catches everyone. What does `get` return when the key is missing? Not an error — `undefined`. And TypeScript builds that possibility into the return type:

```console runnable
$ cat > lookup.ts <<'EOF'
const m = new Map<string, number>()
m.set("ada", 90)
const found = m.get("ada")
const missing = m.get("nope")
EOF

$ tsc --declaration --emitDeclarationOnly lookup.ts

$ cat lookup.d.ts
declare const m: Map<string, number>;
declare const found: number | undefined;
declare const missing: number | undefined;
```

Look at the type of `found`: not `number`, but `number | undefined`. The compiler cannot know, from the types alone, whether a given key is present — so it tells the truth. Even `found`, which you and I can see was just set, is typed `number | undefined`, because the type system does not track that `"ada"` is a live key. This is the compiler protecting you: before you can treat the result as a `number`, you have to deal with the `undefined` case, which is exactly the bug a plain-object lookup would let you walk into. The module [[narrowing]] is all about handling that `| undefined` cleanly.

```quiz
id: ms-get-undefined
question: "For `const m = new Map<string, number>()`, what type does `m.get(k)` return?"
options:
  - text: "`number | undefined` — the key might not be present, so the compiler includes `undefined`"
    correct: true
  - "`number` — it always returns the value type"
  - "`number | null` — a missing key gives `null`"
  - "It throws when the key is missing"
explain: "`Map.get` returns the value type *or* `undefined`, because the compiler cannot prove a key is present. A missing key gives `undefined` at runtime, and the type reflects that — you must handle the `undefined` before using the result as a `number`."
```

## Set: unique values

A `Set<T>` holds values of type `T` with no duplicates. Add with `add`, test with `has`, and duplicates simply do not take:

```console runnable
$ cat > tags.ts <<'EOF'
const tags = new Set<string>(["ts", "js", "ts"])
console.log(tags.size)
console.log(tags.has("ts"))
console.log([...tags])
console.log(tags)
EOF

$ node tags.ts
2
true
[ 'ts', 'js' ]
Set(2) { 'ts', 'js' }
```

Three values went in — `"ts"`, `"js"`, `"ts"` — but the size is `2`, because the second `"ts"` was a duplicate and dropped. Spreading a `Set` with `[...tags]` gives an array of its values in insertion order, which is the usual way to get a plain array back out.

That drop-the-duplicates behavior gives you the shortest dedupe in JavaScript: wrap an array in a `Set` and spread it back out.

```console runnable
$ cat > dedupe.ts <<'EOF'
const nums = [1, 1, 2, 3, 3, 3]
console.log([...new Set(nums)])
EOF

$ node dedupe.ts
[ 1, 2, 3 ]
```

## Iterating, in insertion order

Both collections are iterable, and both yield their contents in the order you inserted them — a guarantee a plain object does not make for all key kinds. A `Map` yields `[key, value]` pairs, which you can destructure right in the loop:

```console runnable
$ cat > iterate.ts <<'EOF'
const scores = new Map<string, number>()
scores.set("ada", 90)
scores.set("linus", 85)
for (const [name, score] of scores) {
  console.log(name, score)
}
EOF

$ node iterate.ts
ada 90
linus 85
```

A `Map` also hands you its parts separately: `keys()`, `values()`, and `entries()` each return an iterator, which you spread into an array when you want one. And `delete` returns a boolean telling you whether the key was there:

```console runnable
$ cat > views.ts <<'EOF'
const m = new Map<string, number>([["a", 1], ["b", 2], ["c", 3]])
console.log([...m.keys()])
console.log([...m.values()])
console.log(m.delete("b"))
console.log(m.has("b"))
console.log([...m.entries()])
EOF

$ node views.ts
[ 'a', 'b', 'c' ]
[ 1, 2, 3 ]
true
false
[ [ 'a', 1 ], [ 'c', 3 ] ]
```

```quiz
id: ms-dedupe
question: "What is the shortest way to remove duplicates from an array `arr`?"
options:
  - text: "`[...new Set(arr)]` — a `Set` drops duplicates, and the spread turns it back into an array"
    correct: true
  - "`arr.unique()` — arrays have a built-in `unique` method"
  - "`new Map(arr)` — a `Map` removes duplicate values"
  - "`arr.filter(Set)` — pass the `Set` constructor as the predicate"
explain: "A `Set` keeps only unique values, so `new Set(arr)` drops duplicates; `[...]` spreads the Set back into an array, preserving insertion order. There is no `Array.prototype.unique`."
```

```quiz
id: ms-size
question: "How do you read how many entries a `Map` holds?"
options:
  - text: "`m.size` — a property, with no parentheses"
    correct: true
  - "`m.size()` — a method call"
  - "`m.length` — like an array"
  - "`Object.keys(m).length`"
explain: "Both `Map` and `Set` expose `size` as a property (no parentheses). `length` is for arrays and strings; `Object.keys` works on plain objects, not on a `Map`."
```

```mistakes
- **Treating `get`'s result as the value type.** `m.get(k)` is `V | undefined`. Reaching for `.toFixed()` or a property on it without handling the `undefined` is a compile error under strict — and the whole point of using a typed `Map`.
- **Writing `size()` with parentheses.** `size` is a property on both `Map` and `Set`. `m.size()` throws "size is not a function".
- **Using a plain object when keys are not strings.** Object keys are coerced to strings, so `{ [1]: "a" }` and `{ ["1"]: "b" }` collide. A `Map` keys by the real value, so a number key and a string key stay distinct.
- **Comparing objects by value in a `Set`.** A `Set` treats two different object references as different members, even if their contents match. `new Set([{a:1}, {a:1}])` has size 2.
```

## Practice

```task
id: ms-build-index
title: Build a word-count Map
goal: |
  Work in `~/lab/the-standard-library/collections`. Write `count.ts` that takes the array `["red", "blue", "red", "green", "blue", "red"]`, builds a `Map<string, number>` counting how many times each word appears, and prints the map.

  Use `map.get(word) ?? 0` to read the current count (remember `get` returns `number | undefined`), add one, and `set` it back. Then print the map. The output must be exactly:

  ```
  Map(3) { 'red' => 3, 'blue' => 2, 'green' => 1 }
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/collections
hints:
  - 'Start with `const counts = new Map<string, number>()`.'
  - 'Loop over the words; for each, `counts.set(word, (counts.get(word) ?? 0) + 1)`.'
  - 'The `?? 0` handles the `undefined` that `get` returns for a word not yet seen.'
checks:
  - name: It builds the counts and prints them in insertion order
    run: cd /home/learner/lab/the-standard-library/collections && node count.ts
    expect: "Map(3) { 'red' => 3, 'blue' => 2, 'green' => 1 }"
  - name: It uses a Map and the nullish default
    run: cd /home/learner/lab/the-standard-library/collections && grep -q 'new Map' count.ts && grep -q '?? 0' count.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-standard-library/collections
  cat > count.ts <<'EOF'
  const words = ["red", "blue", "red", "green", "blue", "red"]
  const counts = new Map<string, number>()
  for (const word of words) {
    counts.set(word, (counts.get(word) ?? 0) + 1)
  }
  console.log(counts)
  EOF
  node count.ts
```

```task
id: ms-dedupe-task
title: Dedupe with a Set
goal: |
  Still in `~/lab/the-standard-library/collections`, write `unique.ts` that takes `[3, 1, 4, 1, 5, 9, 2, 6, 5, 3]`, removes duplicates with a `Set`, and prints the result as an array in first-seen order.

  The output must be exactly:

  ```
  [ 3, 1, 4, 5, 9, 2, 6 ]
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/collections
hints:
  - 'Wrap the array in `new Set(...)`.'
  - 'Spread it back into an array with `[...]`.'
  - 'A `Set` keeps insertion order, so the first occurrence of each number wins.'
checks:
  - name: It prints the deduped array in first-seen order
    run: cd /home/learner/lab/the-standard-library/collections && node unique.ts
    expect: "[ 3, 1, 4, 5, 9, 2, 6 ]"
  - name: It uses a Set
    run: cd /home/learner/lab/the-standard-library/collections && grep -q 'new Set' unique.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-standard-library/collections
  cat > unique.ts <<'EOF'
  const nums = [3, 1, 4, 1, 5, 9, 2, 6, 5, 3]
  console.log([...new Set(nums)])
  EOF
  node unique.ts
```
