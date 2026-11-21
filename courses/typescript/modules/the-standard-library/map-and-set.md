---
id: map-and-set
title: Map and Set
summary: "A plain object makes a poor collection. Its keys can only be strings or symbols, it inherits properties from its prototype, and counting its entries takes an extra step. `Map` and `Set` are built for the job. A `Map` keeps key/value pairs with keys of any type, a `Set` keeps unique values, and both remember insertion order and report their size directly. This lesson builds each one, reads the type parameters the compiler gives them, and shows why `Map.get` always returns the value or `undefined`."
minutes: 25
objectives:
  - "Create a `Map` and use `set`, `get`, `has`, `delete` and `size`"
  - "Read the value-or-`undefined` type that `get` returns, and explain why the compiler adds it"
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
    note: "The runtime guide to Map and Set: why they exist alongside plain objects, and the full method list. This lesson is TypeScript's view of the same two objects."
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: reference
    note: "`Map<K, V>` and `Set<T>` are generic types, which take the key and value types as parameters. [[generics]] covers the `<...>` syntax in full. This lesson only reads the types the compiler fills in."
---

## Why not a plain object?

A plain object is the first thing most people use as a lookup table (`const scores = { ada: 90 }`), and it works for simple cases. Its keys can only be strings and symbols, though. A number key is turned into a string, and an object used as a key becomes the string `"[object Object]"`. It inherits properties from its prototype, so `scores["toString"]` is a function you never put there. And it has no `size`, so you count keys with `Object.keys(obj).length`. JavaScript has two types built for collections, and TypeScript types both precisely.

`Map` is a collection of key/value pairs where the key can be any type. `Set` is a collection of unique values. Both remember the order you inserted things, and both tell you their size directly.

## Map: a keyed collection

Create a `Map<K, V>` (the key type, then the value type) and fill it with `set`:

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

`set(key, value)` adds or overwrites a pair, `get(key)` reads one back and `has(key)` tests for a key without reading it. `size` is a property, not a method, so it takes no parentheses. When Node prints a `Map`, it shows the count and then the pairs in the order you inserted them, with `=>` between each key and its value.

The angle brackets `<string, number>` give the key and value types. You rarely have to write them. If you pass initial pairs to the constructor, the compiler reads the types from them, as a declaration file shows:

```console runnable
$ cat > prices.ts <<'EOF'
const prices = new Map([["pen", 2], ["mug", 9]])
EOF

$ tsc --declaration --emitDeclarationOnly prices.ts

$ cat prices.d.ts
declare const prices: Map<string, number>;
```

The compiler saw `[["pen", 2], ...]` (an array of `[string, number]` pairs) and inferred `Map<string, number>` on its own. You only write the type parameters yourself when you start from an empty `Map`, which has nothing to infer from.

## Why `get` can return `undefined`

What does `get` return when the key is missing? It does not throw. It returns `undefined`, and TypeScript builds that possibility into the return type:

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

`found` is typed `number | undefined`, not `number`. From the types alone, the compiler cannot know whether a given key is present, so it includes `undefined`. That holds even for `found`, whose key was set on the line before, because the type system does not track which keys a `Map` holds. Before you can use the result as a `number`, you have to handle the `undefined` case. A plain-object lookup typed `Record<string, number>` lets that case through, because its reads are typed `number` whether or not the key exists. [[narrowing]] covers the ways to handle that `| undefined`.

```quiz
id: ms-get-undefined
question: "For `const m = new Map<string, number>()`, what type does `m.get(k)` return?"
options:
  - text: "`number | undefined`, because the key might not be present"
    correct: true
  - "`number`, because `get` always returns the value type"
  - "`number | null`, because a missing key gives `null`"
  - "It throws, because a missing key is an error"
explain: "`Map.get` returns the value type or `undefined`, because the compiler cannot prove a key is present. A missing key gives `undefined` at runtime, and the type reflects that. You must handle the `undefined` before using the result as a `number`."
```

## Set: unique values

A `Set<T>` holds values of type `T` with no duplicates. You add with `add` and test with `has`, and adding a value that is already there does nothing:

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

Three values went in (`"ts"`, `"js"`, `"ts"`), but the size is `2`, because the second `"ts"` was a duplicate and was dropped. Spreading a `Set` with `[...tags]` gives an array of its values in insertion order, which is the usual way to get a plain array back.

This gives the shortest way to remove duplicates from an array in JavaScript. Wrap it in a `Set` and spread it back out:

```console runnable
$ cat > dedupe.ts <<'EOF'
const nums = [1, 1, 2, 3, 3, 3]
console.log([...new Set(nums)])
EOF

$ node dedupe.ts
[ 1, 2, 3 ]
```

## Iterating, in insertion order

Both collections are iterable, and both yield their contents in the order you inserted them. A plain object does not always keep that order, because it lists integer-like keys first, in numeric order. A `Map` yields `[key, value]` pairs, which you can destructure in the loop head:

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

A `Map` also gives you its parts separately. `keys()`, `values()` and `entries()` each return an iterator, which you can spread into an array. `delete` returns a boolean that says whether the key was there:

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
  - text: "`[...new Set(arr)]`, because a `Set` drops duplicates and the spread turns it back into an array"
    correct: true
  - "`arr.unique()`, because arrays have a built-in `unique` method"
  - "`new Map(arr)`, because a `Map` removes duplicate values"
  - "`arr.filter(Set)`, because `Set` works as a predicate"
explain: "A `Set` keeps only unique values, so `new Set(arr)` drops duplicates. `[...]` spreads the `Set` back into an array in insertion order. There is no `Array.prototype.unique`."
```

```quiz
id: ms-size
question: "How do you read how many entries a `Map` holds?"
options:
  - text: "`m.size`, because `size` is a property, read with no parentheses"
    correct: true
  - "`m.size()`, because `size` is a method"
  - "`m.length`, because a `Map` counts like an array"
  - "`Object.keys(m).length`, because a `Map` stores its entries as keys"
explain: "Both `Map` and `Set` expose `size` as a property, with no parentheses. `length` belongs to arrays and strings. `Object.keys(m)` returns an empty array for a `Map`, because its entries are not properties of the object."
```

```mistakes
- **Treating `get`'s result as the value type.** `m.get(k)` is `V | undefined`. Calling `.toFixed()` or reading a property on it without handling the `undefined` is a compile error, because strict checks are on by default. Handle the `undefined` with `??`, `?.` or an `if` first.
- **Writing `size()` with parentheses.** `size` is a property on both `Map` and `Set`. `tsc` rejects `m.size()` with `TS2349`, and at runtime it throws `TypeError: m.size is not a function`.
- **Using a plain object when keys are not strings.** Object keys are coerced to strings, so `obj[1]` and `obj["1"]` are the same entry. A `Map` keys by the real value, so the number `1` and the string `"1"` stay distinct.
- **Expecting a `Set` to compare objects by value.** A `Set` treats two different objects as different members, even if their contents match. `new Set([{a:1}, {a:1}])` has size `2`.
```

## Practice

```task
id: ms-build-index
title: Build a word-count Map
goal: |
  Work in `~/lab/the-standard-library/collections`. Write `count.ts` that takes the array `["red", "blue", "red", "green", "blue", "red"]`, builds a `Map<string, number>` counting how many times each word appears, and prints the map.

  Read each current count with `map.get(word) ?? 0`, since `get` returns `number | undefined`, then add one and `set` it back. The output must be exactly:

  ```
  Map(3) { 'red' => 3, 'blue' => 2, 'green' => 1 }
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/collections
hints:
  - 'Start with `const counts = new Map<string, number>()`.'
  - 'Loop over the words, and for each one call `counts.set(word, (counts.get(word) ?? 0) + 1)`.'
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
  Still in `~/lab/the-standard-library/collections`, write `unique.ts` that takes `[3, 1, 4, 1, 5, 9, 2, 5, 3]`, removes duplicates with a `Set`, and prints the result as an array in first-seen order.

  The output must be exactly:

  ```
  [ 3, 1, 4, 5, 9, 2 ]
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
    expect: "[ 3, 1, 4, 5, 9, 2 ]"
  - name: It uses a Set
    run: cd /home/learner/lab/the-standard-library/collections && grep -q 'new Set' unique.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-standard-library/collections
  cat > unique.ts <<'EOF'
  const nums = [3, 1, 4, 1, 5, 9, 2, 5, 3]
  console.log([...new Set(nums)])
  EOF
  node unique.ts
```
