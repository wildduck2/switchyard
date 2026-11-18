---
id: creating-symbols
title: "Creating symbols"
summary: "A symbol is a primitive value whose purpose is to be unlike every other value, so `Symbol(\"id\")` and `Symbol(\"id\")` are two different symbols even though they share a description. This lesson makes symbols with the `Symbol()` function, reads the optional description and shows that two symbols with the same label are never equal. It shares one symbol across a whole program through the global registry with `Symbol.for` and `Symbol.keyFor`, and shows why `new Symbol()` is a type error."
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
    note: "The inverse of `Symbol.for`. Given a symbol from the global registry, it returns the string key that the symbol was registered under, and it returns `undefined` for a symbol that was never registered. The second half of this lesson uses it to tell a registry symbol from a local one."
  - title: "MDN: Symbol.prototype.description"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/description
    kind: reference
    note: "The read-only property that returns the label you passed to `Symbol()`, or `undefined` if you passed none. The label helps with debugging, but it is not the symbol's identity, which is why two symbols with the same description are still different."
---

## A primitive made for identity

[[values-and-primitive-types]] covers the seven primitive types, `string`, `number`, `boolean`, `bigint`, `symbol`, `null` and `undefined`. You use six of them all the time. The odd one out is `symbol`, and its reason to exist is identity. Every symbol is unique, different from every other symbol ever made. You create one by calling the `Symbol()` function, optionally with a string description:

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

The four lines show four facts. `typeof a` is `"symbol"`. A symbol is a primitive, not an object, and `typeof` names it directly, unlike `null`, whose `typeof` is `"object"`. `a.description` is the string you passed, `"id"`. `a === b` is `false`, because `a` and `b` were made from the same description `"id"`, and they are still two different symbols. The description is a label, never the identity. Last, `a.toString()` is `"Symbol(id)"`, the readable form. You have to ask for that string, because JavaScript never converts a symbol to a string on its own. `"" + a` is error `TS2469` in `tsc`, and at runtime it throws `TypeError: Cannot convert a Symbol value to a string`.

`node` runs the file without checking types. If you run `tsc --noEmit make.ts`, it reports `TS2367` at `a === b`, saying that the types `typeof a` and `typeof b` have no overlap. The compiler gives each `const` symbol its own type, so it already knows that the comparison can never be `true`. The unique-symbol-types lesson explains that type.

```quiz
id: cs-equality
question: "What does `Symbol(\"id\") === Symbol(\"id\")` evaluate to?"
options:
  - text: "`false`, because every `Symbol()` call makes a new unique symbol"
    correct: true
  - "`true`, because symbols with the same description are equal"
  - "`true`, because the description is cached and reused"
  - "It throws, because symbols cannot be compared"
explain: "Each call to `Symbol()` returns a new, unique value. The description is only a label for debugging, so two symbols that share the description `\"id\"` are still different and compare unequal. Being unique is what a symbol is for."
```

## The description is for humans, not for identity

Because the description of a symbol is only a label, it can be `undefined`. You can make a symbol with no description at all, and reading `.description` on it gives `undefined`, not an empty string:

```console runnable
$ cat > desc.ts <<'EOF'
const nameless = Symbol()
console.log(String(nameless.description))
EOF

$ node desc.ts
undefined
```

`String(...)` turns the `undefined` value into the string `"undefined"`, and `console.log` prints it. The description carries no meaning to the language. If you need the same symbol in two different places, a shared description will not do it. You need the global registry, which comes next.

## Sharing a symbol through the global registry

Sometimes you want the same symbol in two places that cannot pass a value between them, such as two scripts, or a library and its plugin. For that there is a global symbol registry, keyed by string. `Symbol.for(key)` returns the one symbol registered under `key`. It creates the symbol the first time and returns that same symbol every time after:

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

Now `x === y` is `true`, because both calls asked the registry for the symbol under `"app.id"`, and the registry returned the same one. `Symbol.keyFor(x)` gives back the registration key, `"app.id"`. The last line is the contrast that matters. `local` was made with a plain `Symbol("app.id")` call, so it is not in the registry even though its description matches, and `Symbol.keyFor(local)` is `undefined`. Registry symbols and plain symbols are kept apart, and only `Symbol.for` reaches the shared ones.

`tsc --noEmit registry.ts` reports `TS2367` at `x === y`, the same error as for `a === b` in `make.ts`. This time the compiler is wrong. It gives each `const` symbol its own type and does not know that `Symbol.for` returns the same symbol for the same key, so it calls a comparison impossible that is `true` at runtime. If you compare registry symbols in checked code, annotate the constants as `symbol`, as in `const x: symbol = Symbol.for("app.id")`, and the error goes away.

```quiz
id: cs-registry
question: "When does `Symbol.for(\"k\") === Symbol.for(\"k\")` hold?"
options:
  - text: "Always, because both calls return the single registry symbol for the key `\"k\"`"
    correct: true
  - "Never, because each call makes a new symbol"
  - "Only within the same function, because the registry is local to a scope"
  - "Only after a `Symbol.keyFor` call, because that call registers the key"
explain: "`Symbol.for` looks the key up in the global symbol registry and returns the same symbol every time, so two `Symbol.for(\"k\")` calls are equal. A plain `Symbol(\"k\")` always makes a new symbol and ignores the registry."
```

## There is no `new Symbol()`

`Number`, `String` and `Boolean` can be called with `new` to make a wrapper object, which is rarely useful. `Symbol` cannot, and neither can `BigInt`. `Symbol` is a plain function, not a constructor, and TypeScript rejects the attempt before you run it:

```console runnable
$ cat > newsym.ts <<'EOF'
const s = new Symbol("nope")
EOF

$ tsc --noEmit newsym.ts
newsym.ts(1,11): error TS7009: 'new' expression, whose target lacks a construct signature, implicitly has an 'any' type.
```

The position `(1,11)` points at `new`. `TS7009` says that `Symbol` has no construct signature, so the `new` expression would have the type `any`, which `strict` does not allow. At runtime the same line throws `TypeError: Symbol is not a constructor`. Always call `Symbol(...)` as a plain function. MDN gives the reason for the rule. It stops you from creating a `Symbol` wrapper object when you meant to create a new symbol value. If you do need a wrapper object, `Object(sym)` makes one.

```mistakes
- **Expecting symbols with the same description to be equal.** `Symbol("x") === Symbol("x")` is `false`. The description is a label, and only `Symbol.for("x")` returns a shared symbol.
- **Writing `new Symbol()`.** It is error `TS7009` and a runtime `TypeError`. Call `Symbol()` as a function.
- **Confusing `Symbol.for` with `Symbol`.** `Symbol("k")` makes a new unregistered symbol every time, and `Symbol.for("k")` returns the one registry symbol for that key.
- **Treating the description as data.** `.description` is for debugging only. Never branch on it, because it can be `undefined` and two symbols can share it.
- **Joining a symbol into a string with `+`.** `"key: " + sym` is error `TS2469` and throws a `TypeError` at runtime. Use `sym.toString()`, `String(sym)` or `sym.description`.
```

## Practice

```task
id: cs-unique
title: Prove two symbols are distinct
goal: |
  Work in `~/lab/symbols-and-well-known-symbols`. Write `distinct.ts` with two parts:

  - Two symbols, `a` and `b`, made with the same description `"key"`.
  - Two `console.log` calls that print `typeof a` and then `a === b`.

  `tsc` reports `TS2367` for this comparison, as the lesson showed, so the check runs the file with `node`, which does not check types. The output of `node distinct.ts` must be exactly:

  ```
  symbol
  false
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols
hints:
  - 'Make them with `Symbol("key")` twice.'
  - 'Print `typeof` of the first symbol, then the `===` comparison.'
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
  Work in `~/lab/symbols-and-well-known-symbols`. Write `shared.ts` with two parts:

  - Two constants, `a` and `b`, each set with `Symbol.for("switchyard.token")`.
  - Two `console.log` calls that print `a === b` and then `Symbol.keyFor(a)`.

  As the lesson showed, `tsc` reports `TS2367` for this comparison although it is `true` at runtime, so the check runs the file with `node`. The output of `node shared.ts` must be exactly:

  ```
  true
  switchyard.token
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols
hints:
  - 'Use `Symbol.for("switchyard.token")` for both constants.'
  - 'Registry symbols with the same key are equal.'
  - '`Symbol.keyFor(sym)` returns the string key that the symbol was registered under.'
checks:
  - name: Registry symbols are equal and keep their key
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
