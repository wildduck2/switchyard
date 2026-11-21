---
id: symbols-as-keys
title: "Symbols as keys"
summary: "A symbol can be a property key, and because every symbol is unique, it is a key that cannot collide with any other. That makes it a good way to attach extra data to an object you do not own, with no risk of a clash with the object's own properties or with another library's keys. This lesson stores a value under a symbol key and shows that `Object.keys`, `for...in` and `JSON.stringify` all skip symbol keys. It lists them with `Object.getOwnPropertySymbols`, and shows that two separate symbol keys never collide."
minutes: 24
objectives:
  - "Use a symbol as a computed property key with `[sym]` syntax"
  - "Read and write a value stored under a symbol key"
  - "Explain why symbol keys are skipped by `Object.keys`, `for...in` and `JSON.stringify`"
  - "Retrieve symbol keys with `Object.getOwnPropertySymbols`"
  - "See that two separate symbol keys never collide"
sources:
  - title: "MDN: Symbol (Finding Symbol Properties on Objects)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol#finding_symbol_properties_on_objects
  - title: "MDN: Object.getOwnPropertySymbols()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/getOwnPropertySymbols
  - title: "MDN: Enumerability and ownership of properties"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Enumerability_and_ownership_of_properties
resources:
  - title: "MDN: Object.keys()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/keys
    kind: docs
    note: "Returns an array of the own enumerable string-keyed property names of an object, and never its symbol keys. This lesson relies on that behavior to keep a symbol key out of ordinary iteration."
  - title: "MDN: JSON.stringify()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/JSON/stringify
    kind: reference
    note: "The reference for converting a value to JSON. Its description says that all symbol-keyed properties are ignored, even when you pass a `replacer`, which is why data under a symbol key stays on the object but never appears in the JSON output."
---

## A key that cannot clash

The creating-symbols lesson made symbols. Their first use is as property keys. Any symbol can be a key on an object, written in the brackets of a computed key, `[sym]`. Because the symbol is unique, the key it creates is unique too, so no string property and no other symbol can ever be the same key. That makes a symbol a safe way to put a value on an object without the risk of overwriting something:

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

Read those five lines against the object `{ name: "Ada", [id]: 42 }`. Reading the symbol key back with `user[id]` gives `42`, so storing and reading a value works the same as with a string key. After that, the symbol key stays out of sight. `Object.keys(user)` is `[ 'name' ]`, with no symbol key listed. `JSON.stringify(user)` is `{"name":"Ada"}`, with the symbol key left out of the JSON. The `for...in` loop prints only `name`. Yet `Object.getOwnPropertySymbols(user).length` is `1`, which shows that the symbol key is there. It is hidden from every way of walking an object that works with string keys.

The type annotation `{ name: string; [id]: number }` uses the same brackets. Because `id` is a `const`, TypeScript can use it as a property name in a type, which the unique-symbol-types lesson explains.

Being hidden is the useful part. A symbol key is there when you ask for it by symbol, and absent from the ordinary listing, looping and JSON output that the rest of your program uses. Data you attach this way stays out of all of them.

```quiz
id: sak-invisible
question: "Which of these includes a symbol-keyed property?"
options:
  - text: "`Object.getOwnPropertySymbols(obj)`, because it lists only the symbol keys of an object"
    correct: true
  - "`Object.keys(obj)`, because it lists every own key"
  - "`JSON.stringify(obj)`, because it writes out every property"
  - "A `for...in` loop over `obj`, because it visits every enumerable key"
explain: "`Object.keys`, `for...in` and `JSON.stringify` all walk only string-keyed properties, so each of them skips a symbol key. `Object.getOwnPropertySymbols` is the method made for listing the symbol keys of an object."
```

## Two symbols never collide

The reason to use a symbol key instead of a string is that it cannot collide. Imagine two unrelated pieces of code, a cache layer and an auth layer, that each want to tag the same object. If both used a string key such as `"meta"`, the second would overwrite the first. With a symbol each, both tags live side by side, because two symbols are different keys even when their descriptions match:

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

Both tags survive. `record[cacheKey]` is `"hit"` and `record[authKey]` is `"admin"`, side by side on the same object, and the plain `id` property is untouched. The last line lists both symbol keys by their descriptions, `[ 'cache', 'auth' ]`. Neither layer had to know about the other or agree on a name. The `record` is typed `any` here so that the two layers can add keys freely. The well-known-symbols lesson shows the same idea in the language itself, which uses symbol keys such as `Symbol.iterator` so that its own methods never clash with yours.

```quiz
id: sak-collision
question: "Why can a cache layer and an auth layer both tag the same object with a symbol key without clashing?"
options:
  - text: "Each uses its own unique symbol, because two symbols are different keys even when their descriptions match"
    correct: true
  - "Symbol keys go into a separate hidden object, because each layer gets its own storage"
  - "The second write is ignored, because a symbol key can be set only once"
  - "Each object can hold only one symbol per layer, because symbols are grouped by caller"
explain: "Two symbols are always different keys, whatever their descriptions, so `obj[cacheKey]` and `obj[authKey]` are separate properties. A string key such as `\"meta\"` used by both layers would collide, and unique symbols never do."
```

```mistakes
- **Expecting symbol keys in `Object.keys` or JSON.** Every walk over string keys skips them. Use `Object.getOwnPropertySymbols` to see them, and expect them to be missing from `JSON.stringify` output.
- **Using a symbol key when a string key is fine.** A symbol gives you a key that cannot collide and stays out of listings. For the ordinary data of an object, a plain string key is clearer.
- **Assuming that data under a symbol key is private.** It is hidden from listings, not secret, because `Object.getOwnPropertySymbols` and `Reflect.ownKeys` still show it. For real privacy, use a `#private` field or a `WeakMap`.
- **Expecting symbol keys to survive `JSON.stringify`.** They do not. If you need the data in JSON, use a string key or add a `toJSON` method.
```

## Practice

```task
id: sak-store
title: Store and hide a value under a symbol key
goal: |
  Work in `~/lab/symbols-and-well-known-symbols/keys`. Write `tag.ts` with three parts:

  - A symbol `const meta = Symbol("meta")`.
  - An object `const doc: any = { title: "Spec" }`, with `"v2"` stored under `doc[meta]`.
  - Two `console.log` calls that print `doc[meta]` and then `Object.keys(doc)`.

  The output of `node tag.ts` must be exactly:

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
  - name: The symbol value reads back but is missing from Object.keys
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
  Work in `~/lab/symbols-and-well-known-symbols/keys`. Write `both.ts` with three parts:

  - Two symbols, `const a = Symbol("a")` and `const b = Symbol("b")`.
  - An object `const obj: any = {}`, with `1` stored under `a` and `2` under `b`.
  - A `console.log` that prints the number of symbol keys, `Object.getOwnPropertySymbols(obj).length`.

  The output of `node both.ts` must be exactly:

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
