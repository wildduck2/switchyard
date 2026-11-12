---
id: index-signatures
title: Index signatures
summary: "When you do not know an object's keys ahead of time — a dictionary of scores, a lookup by id — an index signature types them all at once: `{ [key: string]: number }` says every string key maps to a number. This lesson writes one, mixes it with known members (which must agree with it), and meets the sharp edge that reading a key the object does not have is typed as present but is `undefined` at runtime, and the flag that fixes it."
minutes: 20
objectives:
  - "Type an object with arbitrary keys using an index signature"
  - "Read and write entries by a dynamic key"
  - "Keep declared members compatible with the index value type"
  - "Explain the unsound gap when reading an absent key"
  - "Turn on `noUncheckedIndexedAccess` to add `undefined` to lookups"
sources:
  - title: "TypeScript Handbook: Index Signatures"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#index-signatures
  - title: "tsconfig reference: noUncheckedIndexedAccess"
    url: https://www.typescriptlang.org/tsconfig/#noUncheckedIndexedAccess
  - title: "MDN: Property accessors"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Property_accessors
resources:
  - title: "TypeScript Utility Types: Record"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html#recordkeys-type
    kind: docs
    note: "`Record<K, V>` is often a cleaner way to say the same thing as an index signature, and it can restrict the keys to a known union. Covered fully in the utility-types module."
  - title: "MDN: Map"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Map
    kind: reference
    note: "When keys are truly dynamic and you add and remove them at runtime, a `Map` is often a better fit than an indexed object. The standard-library module compares them."
---

## Typing keys you do not know yet

Sometimes an object is a lookup table: the keys are data, not a fixed list you can write out. An **index signature** types them all in one line — the key's type in brackets, then the value type:

```console runnable
$ mkdir -p ~/lab/objects-and-interfaces/index-signatures

$ cd ~/lab/objects-and-interfaces/index-signatures

$ cat > idx.ts <<'EOF'
interface Scores { [name: string]: number }
const s: Scores = { ada: 90, linus: 85 }
console.log(s.ada, s["linus"])
EOF

$ node idx.ts
90 85
```

`[name: string]: number` reads as "any `string` key maps to a `number`." The name `name` is just documentation — it names nothing real. Now any string key is allowed: `s.ada`, `s["linus"]`, keys read from a file. The value is always typed `number`. The key type is usually `string`; it can also be `number` (for array-like objects) or `symbol`.

## Known members must agree with the index

You can mix a named member with an index signature, but the named member's type must be *assignable to the index value type* — otherwise a lookup by key could return something the signature promised it would not:

```console runnable
$ cat > idxclash.ts <<'EOF'
interface Dict {
  [key: string]: number
  name: string
}
EOF

$ tsc --noEmit idxclash.ts
idxclash.ts(3,3): error TS2411: Property 'name' of type 'string' is not assignable to 'string' index type 'number'.
```

`TS2411` catches the conflict: the index says every string key is a `number`, but `name` is a `string`, and `name` *is* a string key, so the two disagree. Make the named member's type fit the index — here, a `number` — and it is fine:

```console runnable
$ cat > idxmixed.ts <<'EOF'
interface Dict {
  [key: string]: number
  count: number
}
const d: Dict = { count: 2, a: 10, b: 20 }
console.log(d.count, d.a, d.b)
EOF

$ node idxmixed.ts
2 10 20
```

`count` is declared and `number`, which agrees with the index, so the object can hold `count` plus any other numeric keys.

```quiz
id: is-clash
question: "Why does `{ [key: string]: number; name: string }` error with TS2411?"
options:
  - text: "`name` is a string key, so its type must be assignable to the index's value type `number` — and `string` is not"
    correct: true
  - "You cannot mix named members with an index signature"
  - "`name` is a reserved word"
  - "The index key must be `number`"
explain: "A named member is also covered by the index signature, so its type has to fit the index's value type. `name: string` clashes with a `number` index. Make it `number`, or widen the index value type."
```

## The gap: reading a key that is not there

Here is the unsound corner to know about. An index signature types *every* string key as present, so reading a key the object does not actually have type-checks fine — but at runtime you get `undefined`:

```console runnable
$ cat > unchecked.ts <<'EOF'
interface Scores { [name: string]: number }
const s: Scores = { ada: 90 }
const v = s.bob
console.log(v)
EOF

$ node unchecked.ts
undefined
```

The compiler typed `v` as `number`, but `s.bob` was never set, so it is `undefined` — a `number` that is not a number. This is a deliberate hole: checking every lookup for existence would be noisy. When you want the compiler to be honest about it, turn on `noUncheckedIndexedAccess`, and every index read gains `| undefined`:

```console runnable
$ tsc --declaration --emitDeclarationOnly --noUncheckedIndexedAccess unchecked.ts

$ cat unchecked.d.ts
interface Scores {
    [name: string]: number;
}
declare const s: Scores;
declare const v: number | undefined;
```

With the flag, `v` is `number | undefined`, and the compiler makes you handle the missing case — the honest type for a dynamic lookup. It is one of the most valuable strict-adjacent flags for code that reads objects by computed keys.

```mistakes
- **Trusting an index read to be present.** `s.bob` type-checks as `number` even when absent, then is `undefined` at runtime. Turn on `noUncheckedIndexedAccess` so the type says `number | undefined`.
- **Clashing a named member with the index.** A named member must be assignable to the index value type (TS2411). Its type has to fit, because the index covers it too.
- **Reaching for an index signature when the keys are known.** If the keys are a fixed set, a plain object type or a `Record` over a key union is safer — it catches a typo in a key, which an index signature cannot.
- **Forgetting a `Map` exists.** For keys added and removed at runtime, or non-string keys, a `Map` is often cleaner than an indexed object.
```

## Practice

```task
id: is-lookup
title: Build a keyed lookup
goal: |
  Work in `~/lab/objects-and-interfaces/index-signatures`. Write `ages.ts` with `interface Ages { [name: string]: number }`, a `const ages: Ages` holding `ada` → `36` and `linus` → `54`, and print `ages.ada` and `ages["linus"]` on one line separated by a space:

  ```
  36 54
  ```
setup: |
  mkdir -p /home/learner/lab/objects-and-interfaces/index-signatures
hints:
  - 'The signature is `[name: string]: number`.'
  - 'Build `{ ada: 36, linus: 54 }`.'
  - 'Read one with a dot, one with brackets.'
checks:
  - name: The lookup returns both values
    run: cd /home/learner/lab/objects-and-interfaces/index-signatures && node ages.ts
    expect: '36 54'
solution: |
  cd ~/lab/objects-and-interfaces/index-signatures
  cat > ages.ts <<'EOF'
  interface Ages { [name: string]: number }
  const ages: Ages = { ada: 36, linus: 54 }
  console.log(ages.ada, ages["linus"])
  EOF
  node ages.ts
```

```task
id: is-clash-catch
title: Catch an index clash
goal: |
  Still in `~/lab/objects-and-interfaces/index-signatures`, write `clash.ts` with an interface that has a `string` index signature over `number` values but also declares a member `label: string` — a type that cannot agree with the index. Run `tsc --noEmit clash.ts`, capture the output into `err.txt`, and confirm it reported `TS2411`.
setup: |
  mkdir -p /home/learner/lab/objects-and-interfaces/index-signatures
hints:
  - 'Index: `[key: string]: number`. Then add `label: string`.'
  - 'Capture both streams: `tsc --noEmit clash.ts > err.txt 2>&1`.'
  - 'tsc exits non-zero, so add `|| true` if you chain.'
checks:
  - name: The index clash was caught
    run: cd /home/learner/lab/objects-and-interfaces/index-signatures && grep -q 'TS2411' err.txt && echo ok
    expect: ok
solution: |
  cd ~/lab/objects-and-interfaces/index-signatures
  cat > clash.ts <<'EOF'
  interface Config {
    [key: string]: number
    label: string
  }
  EOF
  tsc --noEmit clash.ts > err.txt 2>&1 || true
  cat err.txt
```
