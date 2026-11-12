---
id: empty-and-object-types
title: "The empty and object types"
summary: "Three types read like they should mean \"an object\" and none of them do what a beginner expects: `{}` is every value except `null` and `undefined`, `object` is any non-primitive, and the capitalized `Object` is the wrapper interface that behaves almost exactly like `{}`. This lesson captures each one accepting and rejecting values, shows the trap that `{}` lets you store a number but not read a property, and lands on the types you actually want — `Record<string, unknown>` for a dictionary, a real interface for a known shape, and `unknown` for a truly unknown value."
minutes: 25
objectives:
  - "Explain that `{}` means any value except `null` and `undefined`, not an empty object"
  - "Explain that `object` means any non-primitive value"
  - "Recognize `Object` as the wrapper interface, near-identical to `{}`"
  - "See why you cannot read a property off a `{}`-typed value"
  - "Reach for `Record<string, unknown>`, a real interface, or `unknown` instead"
sources:
  - title: "TypeScript Handbook: The object type"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#object
  - title: "TypeScript Handbook: Record"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html#recordkeys-type
  - title: "MDN: Object"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object
resources:
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
    kind: docs
    note: "How to write the real object shapes — interfaces and index signatures — that you reach for instead of `{}` or `object` once you know what the value holds."
  - title: "TypeScript Handbook: Do's and Don'ts — General Types"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/do-s-and-don-ts.html#general-types
    kind: reference
    note: "The official advice to avoid `Object` and `{}` as types, with what to use in their place — the same conclusion this lesson lands on."
---

## Three near-twins, none of them "an object"

TypeScript has three types that a newcomer reads as "some object": the empty object literal `{}`, the lowercase `object`, and the capitalized `Object`. Each means something different from "an object," and two of them are traps. Getting them straight is the last piece of the top-and-bottom picture, because they sit just below the top: `{}` and `Object` are almost as wide as `unknown`, differing only in whether they admit `null`.

## {} is everything but null and undefined

The biggest surprise: `{}` does **not** mean "an object with no properties." It means *any value that is not `null` or `undefined`*. A number, a string, a boolean — all of them are assignable to `{}`:

```console runnable
$ mkdir -p ~/lab/the-top-and-bottom/empty

$ cd ~/lab/the-top-and-bottom/empty

$ cat > brace.ts <<'EOF'
const a: {} = 42
const b: {} = "hi"
const c: {} = true
const d: {} = { x: 1 }
const e: {} = null
EOF

$ tsc --noEmit brace.ts
brace.ts(5,7): error TS2322: Type 'null' is not assignable to type '{}'.
```

The number, the string, the boolean, and the object literal all pass. Only `null` is rejected (and `undefined` likewise). That is because `{}` describes "has at least the members of the empty object" — and every non-nullish value trivially has zero required members. So `{}` is nearly the top type: it is `unknown` minus `null` and `undefined`. It is almost never what you mean when you type it.

```quiz
id: empty-brace-accepts
question: "Which value is NOT assignable to the type `{}`?"
options:
  - text: "`null` — `{}` accepts every value except `null` and `undefined`"
    correct: true
  - "`42`"
  - "`\"hi\"`"
  - "`{ x: 1 }`"
explain: "`{}` means 'any value that is not null or undefined', not 'an empty object'. Numbers, strings, booleans, and objects all satisfy it; only `null` and `undefined` are rejected."
```

## object is any non-primitive

The lowercase `object` is the one that comes closest to "a non-primitive thing." It accepts objects, arrays, and functions, and *rejects* the primitives — `number`, `string`, `boolean`, and the rest:

```console runnable
$ cat > obj.ts <<'EOF'
const a: object = { x: 1 }
const b: object = [1, 2, 3]
const c: object = 42
EOF

$ tsc --noEmit obj.ts
obj.ts(3,7): error TS2322: Type 'number' is not assignable to type 'object'.
```

The object literal and the array are fine; `42` is not, because a number is a primitive. So `object` is genuinely "not a primitive" — narrower than `{}`, which *does* accept primitives. It is the right type for "any object, I don't care which," such as a function that only ever calls `Object.keys` on its argument. It is still too loose for most uses, because it tells you nothing about the shape.

## Object is the wrapper, and acts like {}

The capitalized `Object` is the global interface every object inherits from. In practice it behaves almost exactly like `{}` — it accepts primitives and rejects only `null` and `undefined`:

```console runnable
$ cat > capital.ts <<'EOF'
const a: Object = 42
const b: Object = "hi"
const c: Object = null
EOF

$ tsc --noEmit capital.ts
capital.ts(3,7): error TS2322: Type 'null' is not assignable to type 'Object'.
```

`42` and `"hi"` pass, `null` fails — the same pattern as `{}`. Because `Object` (like `String` and `Number` from [[values-and-primitive-types]]) is a wrapper type that carries the same confusion as `{}` with none of the clarity of a real shape, the guidance is simply: do not write it. Lint rules such as `@typescript-eslint/ban-types` flag `{}`, `Object`, and bare `object` for exactly this reason.

## The trap: you can store, but cannot read

Here is where `{}` bites in real code. Because it promises only "not null or undefined," the compiler knows *no* properties are guaranteed — so you can assign a rich object to a `{}` but then cannot read anything off it:

```console runnable
$ cat > access.ts <<'EOF'
const val: {} = { label: "duck" }
console.log(val.label)
EOF

$ tsc --noEmit access.ts
access.ts(2,17): error TS2339: Property 'label' does not exist on type '{}'.
```

`val` really holds `{ label: "duck" }` at runtime, but its *type* is `{}`, which guarantees no `label`, so `val.label` is `TS2339`. This is the dead end: `{}` is wide enough to accept almost anything and so narrow in guarantees that you can do almost nothing with it — the worst of both. It behaves like a clumsier `unknown` that forgot to make you narrow.

## What to use instead

Every time you are tempted by `{}`, `object`, or `Object`, one of three precise types is what you actually mean:

- **A dictionary with string keys** → `Record<string, unknown>`. It accepts any object and gives each value the type `unknown`, so you narrow before use — safe and honest:

```console runnable
$ cat > dict.ts <<'EOF'
const dict: Record<string, unknown> = { label: "duck", age: 3 }
const raw = dict.label
if (typeof raw === "string") {
  console.log(raw.toUpperCase())
}
EOF

$ node dict.ts
DUCK
```

Unlike `{}`, you *can* index `dict` — `dict.label` is `unknown`, which you narrow with a `typeof` check before calling `.toUpperCase()`. That is the whole difference: `Record<string, unknown>` lets you reach the values and makes you check them.

- **A known shape** → a real `interface` or type with the fields named. If you know it has a `label: string`, say so, and get checking and autocomplete.
- **A genuinely unknown value** → `unknown`, from earlier in this module. It is the honest top type, and it makes you narrow — which `{}` only pretends to do.

```quiz
id: empty-which-instead
question: "You want to type \"an object used as a string-keyed dictionary whose values you will check before use.\" What fits best?"
options:
  - text: "`Record<string, unknown>` — any object, values typed `unknown` so you narrow before use"
    correct: true
  - "`{}` — it means an empty object"
  - "`object` — it lets you read any property"
  - "`Object` — the dictionary type"
explain: "`Record<string, unknown>` is the dictionary type: it accepts any object and types each value `unknown`, forcing a check before use. `{}` and `Object` accept primitives and let you read nothing; `object` also exposes no properties."
```

```mistakes
- **Reading `{}` as 'empty object'.** It means 'any value except null/undefined'. It accepts `42`, `"hi"`, and `true`, and lets you read no properties.
- **Using `{}` or `Object` for 'some object'.** Both accept primitives and guarantee nothing. Use `object` for 'any non-primitive', or better, a precise type.
- **Typing a dictionary as `object` or `{}`.** You will not be able to index it. Use `Record<string, unknown>` and narrow the values.
- **Choosing `{}` when you mean `unknown`.** `unknown` is the honest 'any value' and forces narrowing. `{}` is `unknown` minus null/undefined, with a worse story for reading.
```

## Practice

```task
id: empty-store-not-read
title: Watch {} accept a value but refuse a read
goal: |
  Work in `~/lab/the-top-and-bottom/empty`. Write `trap.ts` that assigns the object `{ title: "go" }` to a constant typed `{}`, then tries to read `.title` off it. Confirm the compiler rejects the read with `TS2339` — proof that `{}` guarantees no properties even though the value has one.

  Run `tsc --noEmit trap.ts` and confirm it reports the error.
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/empty
hints:
  - 'Annotate the constant `: {}` and assign `{ title: "go" }`.'
  - 'Reading `.title` off a `{}`-typed value is `TS2339`.'
  - 'The check greps the compiler output for the error code.'
checks:
  - name: Reading a property off a {} value is rejected
    run: cd /home/learner/lab/the-top-and-bottom/empty && tsc --noEmit trap.ts 2>&1 | grep -q 'TS2339' && echo caught
    expect: caught
solution: |
  cd ~/lab/the-top-and-bottom/empty
  cat > trap.ts <<'EOF'
  const val: {} = { title: "go" }
  console.log(val.title)
  EOF
  tsc --noEmit trap.ts
```

```task
id: empty-record-dict
title: Use Record for a real dictionary
goal: |
  Still in `~/lab/the-top-and-bottom/empty`, write `config.ts` with `const settings: Record<string, unknown> = { host: "localhost", port: 8080 }`. Read `settings.port`, narrow it with a `typeof === "number"` check, and print it doubled.

  The output must be exactly:

  ```
  16160
  ```
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/empty
hints:
  - 'Type the object as `Record<string, unknown>`.'
  - '`settings.port` is `unknown`, so guard with `if (typeof p === "number")` before arithmetic.'
  - '8080 doubled is 16160.'
checks:
  - name: It narrows the unknown value and prints it doubled
    run: cd /home/learner/lab/the-top-and-bottom/empty && node config.ts
    expect: "16160"
  - name: It uses a Record dictionary and narrows before use
    run: cd /home/learner/lab/the-top-and-bottom/empty && grep -q 'Record<string, unknown>' config.ts && grep -q 'typeof' config.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-top-and-bottom/empty
  cat > config.ts <<'EOF'
  const settings: Record<string, unknown> = { host: "localhost", port: 8080 }
  const p = settings.port
  if (typeof p === "number") {
    console.log(p * 2)
  }
  EOF
  node config.ts
```
