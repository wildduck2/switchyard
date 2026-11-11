---
id: creating-symbols
title: "Creating symbols"
summary: "A symbol is the seventh primitive: a value whose whole purpose is to be unlike every other value, so `Symbol(\"id\")` and `Symbol(\"id\")` are two different symbols even though they share a description. This lesson makes symbols with the `Symbol()` factory, reads the optional description, proves two symbols with the same label are never equal, shares one symbol across a whole program through the global registry with `Symbol.for` and `Symbol.keyFor`, and shows why `new Symbol()` is a type error."
minutes: 24
objectives:
  - "Create a symbol with `Symbol()` and give it a description"
  - "Confirm that two symbols with the same description are not equal"
  - "Read a symbol's `description` and its `toString()`"
  - "Share a symbol across the program with `Symbol.for` and recover its key with `Symbol.keyFor`"
  - "Explain why `new Symbol()` is rejected"
sources:
  - title: "MDN: Symbol"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol
  - title: "MDN: Symbol.for()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/for
  - title: "TypeScript Handbook: Symbols"
    url: https://www.typescriptlang.org/docs/handbook/symbols.html
resources:
  - title: "MDN: Symbol.keyFor()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/keyFor
    kind: docs
    note: "The inverse of `Symbol.for`: given a symbol from the global registry, it returns the string key it was registered under, or `undefined` for a symbol that was never registered. The second half of this lesson uses it to tell a registry symbol from a local one."
  - title: "MDN: Symbol.description"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/description
    kind: reference
    note: "The read-only label you pass to `Symbol()`. It is for debugging only — it is not the symbol's identity, which is why two symbols with the same description are still distinct."
---

## The seventh primitive

You met the seven primitives back in [[values-and-primitive-types]]: `string`, `number`, `boolean`, `bigint`, `symbol`, `null` and `undefined`. Six of them you use constantly. The odd one out is **`symbol`**, and its whole reason to exist is identity: every symbol is unique, guaranteed different from every other symbol ever made, forever. You create one by calling the `Symbol()` factory, optionally with a string description:

```console runnable
$ mkdir -p ~/lab/symbols-and-well-known-symbols

$ cd ~/lab/symbols-and-well-known-symbols

$ cat > make.ts <<'EOF'
const a = Symbol("id")
const b = Symbol("id")
console.log(typeof a)
console.log(a.description)
console.log(a === b)
console.log(a.toString())
EOF

$ node make.ts
symbol
id
false
Symbol(id)
```

Four facts in four lines. `typeof a` is `"symbol"` — this is a primitive, not an object, which is why `typeof` names it directly (unlike `null`, whose `typeof` lies). `a.description` is the string you passed, `"id"`. `a === b` is **`false`**: `a` and `b` were made from the same description `"id"`, and they are still two different symbols — the description is a label, never the identity. And `a.toString()` is `"Symbol(id)"`, the human-readable form, which is also why you cannot accidentally concatenate a symbol into a string without asking.

```quiz
id: cs-equality
question: "What does `Symbol(\"id\") === Symbol(\"id\")` evaluate to?"
options:
  - text: "`false` — every `Symbol()` call makes a brand-new unique symbol"
    correct: true
  - "`true` — symbols with the same description are equal"
  - "`true` — the description is cached"
  - "It throws, because symbols cannot be compared"
explain: "Each call to `Symbol()` returns a fresh, unique value. The description is only a debugging label, so two symbols that share the description `\"id\"` are still distinct and compare unequal. Uniqueness is the entire point of a symbol."
```

## The description is for humans, not for identity

Because a symbol's description is only a label, it can be `undefined` — you are allowed to make a symbol with no description at all. Reading `.description` on a nameless symbol gives back `undefined`, not an empty string:

```console runnable
$ cat > desc.ts <<'EOF'
const nameless = Symbol()
console.log(String(nameless.description))
EOF

$ node desc.ts
undefined
```

The `String(...)` wrapper is only there so `console.log` prints the word `undefined` rather than a blank line. The point stands: the description carries no meaning to the language. If you need two symbols to be *the same* symbol in two different places, a shared description will not do it — you need the global registry, which is next.

## Sharing a symbol through the global registry

Sometimes you do want the same symbol in two places that cannot pass a value between them — two scripts, or a library and its plugin. For that there is a process-wide **registry**, keyed by string. `Symbol.for(key)` returns the one symbol registered under `key`, creating it the first time and handing back that same symbol every time after:

```console runnable
$ cat > registry.ts <<'EOF'
const x = Symbol.for("app.id")
const y = Symbol.for("app.id")
console.log(x === y)
console.log(Symbol.keyFor(x))
const local = Symbol("app.id")
console.log(Symbol.keyFor(local))
EOF

$ node registry.ts
true
app.id
undefined
```

Now `x === y` is **`true`** — both calls asked the registry for the symbol under `"app.id"`, and the registry returned the identical one. `Symbol.keyFor(x)` recovers the registration key, `"app.id"`. The last line is the contrast that matters: `local` was made with the plain `Symbol("app.id")` factory, so it is *not* in the registry even though its description matches, and `Symbol.keyFor(local)` is `undefined`. Registry symbols and plain symbols live in different worlds; only `Symbol.for` reaches the shared one.

```quiz
id: cs-registry
question: "When does `Symbol.for(\"k\") === Symbol.for(\"k\")` hold?"
options:
  - text: "Always — both calls return the single registry symbol for the key `\"k\"`"
    correct: true
  - "Never — each call makes a new symbol"
  - "Only within the same function"
  - "Only if you also call `Symbol.keyFor` first"
explain: "`Symbol.for` looks the key up in a process-global registry and returns the same symbol every time, so two `Symbol.for(\"k\")` calls are equal. Plain `Symbol(\"k\")`, by contrast, always makes a fresh symbol and ignores the registry."
```

## There is no `new Symbol()`

Every other primitive wrapper — `Number`, `String`, `Boolean` — can be called with `new` to make a (rarely useful) wrapper object. `Symbol` deliberately cannot. It is a factory function, not a constructor, and TypeScript rejects the attempt before you even run it:

```console runnable
$ cat > newsym.ts <<'EOF'
const s = new Symbol("nope")
EOF

$ tsc --noEmit newsym.ts
newsym.ts(1,11): error TS7009: 'new' expression, whose target lacks a construct signature, implicitly has an 'any' type.
```

`TS7009` — `Symbol` has no construct signature, so `new Symbol()` is meaningless and the compiler flags it. (At runtime it would throw `TypeError: Symbol is not a constructor`.) Always call `Symbol(...)` as a plain function. The language designers forbade the wrapper on purpose: a symbol's value *is* its identity, and wrapping it in an object would give you two "equal" symbols that are not `===`, defeating the entire feature.

```mistakes
- **Expecting same-description symbols to be equal.** `Symbol("x") === Symbol("x")` is `false`. The description is a label; only `Symbol.for("x")` returns a shared symbol.
- **Writing `new Symbol()`.** It is a `TS7009` error and a runtime `TypeError`. Call `Symbol()` as a function.
- **Confusing `Symbol.for` with `Symbol`.** `Symbol("k")` makes a fresh unregistered symbol every time; `Symbol.for("k")` returns the one registry symbol for that key.
- **Treating the description as data.** `.description` is for debugging only. Never branch on it — it can be `undefined`, and two symbols can share it.
```

## Practice

```task
id: cs-unique
title: Prove two symbols are distinct
goal: |
  Work in `~/lab/symbols-and-well-known-symbols`. Write `distinct.ts` that makes two symbols from the same description `"key"`, prints `typeof` the first (which must be `symbol`), then prints whether they are `===`.

  The output must be exactly:

  ```
  symbol
  false
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols
hints:
  - 'Make them with `Symbol("key")` twice.'
  - 'Print `typeof` the first symbol, then the `===` comparison.'
  - 'Two `Symbol()` calls are never equal.'
checks:
  - name: It prints the type then the inequality
    run: cd /home/learner/lab/symbols-and-well-known-symbols && node distinct.ts
    expect: |
      symbol
      false
solution: |
  cd ~/lab/symbols-and-well-known-symbols
  cat > distinct.ts <<'EOF'
  const a = Symbol("key")
  const b = Symbol("key")
  console.log(typeof a)
  console.log(a === b)
  EOF
  node distinct.ts
```

```task
id: cs-registry-task
title: Share a symbol through the registry
goal: |
  Still in `~/lab/symbols-and-well-known-symbols`, write `shared.ts` that calls `Symbol.for("switchyard.token")` twice into two constants, prints whether they are `===`, then prints `Symbol.keyFor` of the first.

  The output must be exactly:

  ```
  true
  switchyard.token
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols
hints:
  - 'Use `Symbol.for("switchyard.token")` for both constants.'
  - 'Registry symbols with the same key are equal.'
  - '`Symbol.keyFor(sym)` returns the registration key string.'
checks:
  - name: Registry symbols are equal and carry their key
    run: cd /home/learner/lab/symbols-and-well-known-symbols && node shared.ts
    expect: |
      true
      switchyard.token
solution: |
  cd ~/lab/symbols-and-well-known-symbols
  cat > shared.ts <<'EOF'
  const a = Symbol.for("switchyard.token")
  const b = Symbol.for("switchyard.token")
  console.log(a === b)
  console.log(Symbol.keyFor(a))
  EOF
  node shared.ts
```
