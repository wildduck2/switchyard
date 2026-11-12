---
id: symbols-as-keys
title: "Symbols as keys"
summary: "A symbol can be an object's property key, and because every symbol is unique it is a key that cannot collide with any other — ideal for attaching metadata to an object you do not own without risking a clash with its real properties or another library's. This lesson stores a value under a symbol key, shows that symbol keys are skipped by `Object.keys`, `for...in` and `JSON.stringify`, retrieves them with `Object.getOwnPropertySymbols`, and uses two independent symbol keys to prove they never collide."
minutes: 24
objectives:
  - "Use a symbol as a computed property key with `[sym]` syntax"
  - "Read and write a value stored under a symbol key"
  - "Explain why symbol keys are skipped by `Object.keys`, `for...in` and `JSON.stringify`"
  - "Retrieve symbol keys with `Object.getOwnPropertySymbols`"
  - "See that two independent symbol keys never collide"
sources:
  - title: "MDN: Symbol — Using symbols as object properties"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol#using_symbols_as_keys_in_weakmaps
  - title: "MDN: Object.getOwnPropertySymbols()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/getOwnPropertySymbols
  - title: "MDN: Enumerability and ownership of properties"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Enumerability_and_ownership_of_properties
resources:
  - title: "MDN: Object.keys()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/keys
    kind: docs
    note: "Returns an array of a target's own string-keyed enumerable property names — and never its symbol keys. This is the behaviour that makes a symbol key invisible to ordinary iteration, which this lesson relies on."
  - title: "MDN: JSON.stringify()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/JSON/stringify
    kind: reference
    note: "Serializes string-keyed properties only; symbol keys are dropped entirely. The reason symbol-keyed metadata survives in memory but never leaks into a serialized payload."
---

## A key that cannot clash

The last lesson made symbols. Their first real job is as **property keys**. Any symbol can be a key on an object, written with computed-key brackets, `[sym]`. Because the symbol is unique, the key it creates is unique too: no string property, and no other symbol, can ever be the same key. That makes a symbol the safe way to hang a value on an object without fear of overwriting something:

```console runnable
$ mkdir -p ~/lab/symbols-and-well-known-symbols/keys

$ cd ~/lab/symbols-and-well-known-symbols/keys

$ cat > keys.ts <<'EOF'
const id = Symbol("id")
const user: { name: string; [id]: number } = { name: "Ada", [id]: 42 }

console.log(user[id])
console.log(Object.keys(user))
console.log(JSON.stringify(user))
console.log(Object.getOwnPropertySymbols(user).length)
for (const k in user) {
  console.log("enumerated:", k)
}
EOF

$ node keys.ts
42
[ 'name' ]
{"name":"Ada"}
1
enumerated: name
```

Read those five lines against the object `{ name: "Ada", [id]: 42 }`. Reading the symbol key back with `user[id]` gives `42` — storing and retrieving works exactly like a string key. After that, the symbol key goes quiet. `Object.keys(user)` is `[ 'name' ]` — the symbol key is not listed. `JSON.stringify(user)` is `{"name":"Ada"}` — the symbol key is dropped from the serialized output entirely. The `for...in` loop prints only `name`. Yet `Object.getOwnPropertySymbols(user).length` is `1`, proving the symbol key is really there — it is just invisible to every *string*-based way of walking an object.

This invisibility is the feature. A symbol key is present when you ask for it by symbol, and absent from the ordinary iteration, enumeration and serialization that the rest of your program (and `JSON`) uses. Metadata you attach this way does not leak.

```quiz
id: sak-invisible
question: "Which of these includes a symbol-keyed property?"
options:
  - text: "`Object.getOwnPropertySymbols(obj)`"
    correct: true
  - "`Object.keys(obj)`"
  - "`JSON.stringify(obj)`"
  - "A `for...in` loop over `obj`"
explain: "`Object.keys`, `for...in` and `JSON.stringify` all walk only string-keyed enumerable properties, so a symbol key is skipped by every one of them. The dedicated `Object.getOwnPropertySymbols` is the way to list an object's symbol keys."
```

## Two symbols never collide

The reason to reach for a symbol key instead of a string is collision safety. Imagine two unrelated pieces of code — a cache layer and an auth layer — each wanting to tag the same object. If both used a string key like `"meta"`, the second would clobber the first. With a symbol each, both tags coexist, because the two symbols are different keys even if their descriptions match:

```console runnable
$ cat > nocollide.ts <<'EOF'
const cacheKey = Symbol("cache")
const authKey = Symbol("auth")

const record: any = { id: 1 }
record[cacheKey] = "hit"
record[authKey] = "admin"

console.log(record[cacheKey])
console.log(record[authKey])
console.log(Object.getOwnPropertySymbols(record).map((s) => s.description))
EOF

$ node nocollide.ts
hit
admin
[ 'cache', 'auth' ]
```

Both tags survive: `record[cacheKey]` is `"hit"` and `record[authKey]` is `"admin"`, side by side on the same object, with the plain `id` property untouched. The final line lists both symbol keys by description, `[ 'cache', 'auth' ]`. Neither layer had to know about the other or agree on a name. This is exactly how real libraries attach private state to objects they hand back to you, and the pattern the well-known symbols (later in this module) are built on.

```quiz
id: sak-collision
question: "Why can a cache layer and an auth layer both tag the same object with a symbol key without clashing?"
options:
  - text: "Each uses its own unique symbol, which is a distinct key even if the descriptions match"
    correct: true
  - "Symbol keys are stored in a separate hidden object"
  - "The second write is silently ignored"
  - "Symbols can only be written once per object"
explain: "Two symbols are always distinct keys, regardless of description, so `obj[cacheKey]` and `obj[authKey]` are different slots. A string key like `\"meta\"` used by both layers would collide; unique symbols never do."
```

```mistakes
- **Expecting symbol keys in `Object.keys` or JSON.** They are skipped by every string-based walk. Use `Object.getOwnPropertySymbols` to see them, and know they vanish from `JSON.stringify`.
- **Reaching for a symbol key when a string key is fine.** Symbols buy collision safety and invisibility. For an object's own ordinary data, a plain string key is clearer.
- **Assuming symbol-keyed data is truly private.** It is hidden from iteration, not secret — `Object.getOwnPropertySymbols` and `Reflect.ownKeys` still reveal it. For real privacy use a `#private` field or a `WeakMap`.
- **Relying on symbol keys surviving serialization.** They do not. If you need the data in a JSON payload, use a string key or add a `toJSON` method.
```

## Practice

```task
id: sak-store
title: Store and hide a value under a symbol key
goal: |
  Work in `~/lab/symbols-and-well-known-symbols/keys`. Write `tag.ts` that makes a symbol `const meta = Symbol("meta")`, builds an object `const doc: any = { title: "Spec" }`, stores `"v2"` under `doc[meta]`, then prints `doc[meta]`, then prints `Object.keys(doc)`.

  The output must be exactly:

  ```
  v2
  [ 'title' ]
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/keys
hints:
  - 'Write the symbol key with `doc[meta] = "v2"`.'
  - 'Read it back with `doc[meta]`.'
  - '`Object.keys` lists only the string key `title`.'
checks:
  - name: The symbol value reads back but is absent from Object.keys
    run: cd /home/learner/lab/symbols-and-well-known-symbols/keys && node tag.ts
    expect: |
      v2
      [ 'title' ]
solution: |
  cd ~/lab/symbols-and-well-known-symbols/keys
  cat > tag.ts <<'EOF'
  const meta = Symbol("meta")
  const doc: any = { title: "Spec" }
  doc[meta] = "v2"
  console.log(doc[meta])
  console.log(Object.keys(doc))
  EOF
  node tag.ts
```

```task
id: sak-two-keys
title: Prove two symbol keys coexist
goal: |
  Still in `~/lab/symbols-and-well-known-symbols/keys`, write `both.ts` with two symbols `a = Symbol("a")` and `b = Symbol("b")`, an object `obj: any = {}`, store `1` under `a` and `2` under `b`, then print the count of symbol keys with `Object.getOwnPropertySymbols(obj).length`.

  The output must be exactly:

  ```
  2
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/keys
hints:
  - 'Store both values, then count with `Object.getOwnPropertySymbols(obj).length`.'
  - 'Two different symbols make two different keys.'
  - 'The count should be `2`.'
checks:
  - name: Both symbol keys are present
    run: cd /home/learner/lab/symbols-and-well-known-symbols/keys && node both.ts
    expect: '2'
solution: |
  cd ~/lab/symbols-and-well-known-symbols/keys
  cat > both.ts <<'EOF'
  const a = Symbol("a")
  const b = Symbol("b")
  const obj: any = {}
  obj[a] = 1
  obj[b] = 2
  console.log(Object.getOwnPropertySymbols(obj).length)
  EOF
  node both.ts
```
