---
id: empty-and-object-types
title: "The empty and object types"
summary: "Three types read as if they meant an object, and none of them does what a beginner expects. `{}` is every value except `null` and `undefined`, `object` is any value that is not a primitive, and the capitalized `Object` is the interface of `Object.prototype`, which behaves almost exactly like `{}`. This lesson shows each one accepting and rejecting values, and shows that `{}` lets you store an object but not read its properties. It ends with the types that you usually want: `Record<string, unknown>` for a dictionary, a real interface for a known shape and `unknown` for a value that could be anything."
minutes: 25
objectives:
  - "Explain that `{}` means any value except `null` and `undefined`, not an empty object"
  - "Explain that `object` means any value that is not a primitive"
  - "Recognize `Object` as the interface of `Object.prototype`, nearly the same as `{}`"
  - "See why you cannot read a property from a value typed `{}`"
  - "Use `Record<string, unknown>`, a real interface or `unknown` instead"
sources:
  - title: "TypeScript Handbook: More on Functions (object)"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#object
  - title: "TypeScript Handbook: Utility Types (Record<Keys, Type>)"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html#recordkeys-type
  - title: "MDN: Object"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object
resources:
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
    kind: docs
    note: "The handbook chapter on object types. It shows how to write interfaces and index signatures, the precise shapes to use instead of `{}` or `object` once you know what a value holds."
  - title: "TypeScript Handbook: Do's and Don'ts (General Types)"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/do-s-and-don-ts.html#general-types
    kind: reference
    note: "The official advice not to use `Number`, `String`, `Boolean`, `Symbol` or `Object` as types. It recommends the lowercase primitive types, and the non-primitive `object` type in place of `Object`."
---

## Three types that look like objects

TypeScript has three types that a newcomer reads as "some object": the empty object type `{}`, the lowercase `object` and the capitalized `Object`. Each means something different from an object, and two of them are traps. They complete the picture of the top and bottom types, because they sit close to the top. `{}` and `Object` are almost as wide as `unknown`, and they differ from it only in rejecting `null` and `undefined`.

## `{}` is everything except `null` and `undefined`

The biggest surprise is that `{}` does not mean an object with no properties. It means any value that is not `null` or `undefined`. A number, a string and a boolean are all assignable to `{}`:

```console runnable
$ mkdir -p ~/lab/the-top-and-bottom/empty

$ cd ~/lab/the-top-and-bottom/empty

$ cat > brace.ts <<'EOF'
const a: {} = 42
const b: {} = "hi"
const c: {} = true
const d: {} = { x: 1 }
const e: {} = null
const f: {} = undefined
EOF

$ tsc --noEmit brace.ts
brace.ts(5,7): error TS2322: Type 'null' is not assignable to type '{}'.
brace.ts(6,7): error TS2322: Type 'undefined' is not assignable to type '{}'.
```

The number, the string, the boolean and the object literal all pass. `null` is rejected at `(5,7)`, the variable `e`, and `undefined` at `(6,7)`, the variable `f`. The reason is that `{}` describes a value with at least the members of the empty object, and every value except `null` and `undefined` has those zero required members. So `{}` is nearly the top type, `unknown` without `null` and `undefined`. It is almost never what you mean when you write it.

```quiz
id: empty-brace-accepts
question: "Which value is not assignable to the type `{}`?"
options:
  - text: "`null`, because `{}` accepts every value except `null` and `undefined`"
    correct: true
  - "`42`, because a number is not an object"
  - "`\"hi\"`, because a string is a primitive"
  - "`{ x: 1 }`, because `{}` means an object with no properties"
explain: "`{}` means any value that is not `null` or `undefined`, not an empty object. Numbers, strings, booleans and objects all satisfy it, and only `null` and `undefined` are rejected."
```

## `object` is any non-primitive

The lowercase `object` is the type of a value that is not a primitive. It accepts objects, arrays and functions, and it rejects the primitives, such as `number`, `string` and `boolean`:

```console runnable
$ cat > obj.ts <<'EOF'
const a: object = { x: 1 }
const b: object = [1, 2, 3]
const c: object = () => 1
const d: object = 42
EOF

$ tsc --noEmit obj.ts
obj.ts(4,7): error TS2322: Type 'number' is not assignable to type 'object'.
```

The object literal, the array and the function are fine, and `42` fails at `(4,7)`, the variable `d`, because a number is a primitive. So `object` means not a primitive, which is narrower than `{}`, because `{}` accepts primitives. It is the right type for any object at all, such as the argument of a function that only passes it to `Object.keys`. It is still too loose for most uses, because it says nothing about the shape, and reading a property such as `x` from an `object` is `TS2339`.

## `Object` behaves like `{}`

The capitalized `Object` is the global interface that describes the members every object inherits from `Object.prototype`, such as `toString`. In practice it behaves almost exactly like `{}`. It accepts primitives and rejects only `null` and `undefined`:

```console runnable
$ cat > capital.ts <<'EOF'
const a: Object = 42
const b: Object = "hi"
const c: Object = null
EOF

$ tsc --noEmit capital.ts
capital.ts(3,7): error TS2322: Type 'null' is not assignable to type 'Object'.
```

`42` and `"hi"` pass, and `null` fails at `(3,7)`, the same pattern as `{}`. `Object` belongs with `String` and `Number`, the capitalized wrapper types that [[values-and-primitive-types]] warns against. It carries the same confusion as `{}` and none of the clarity of a real shape, so do not write it. The typescript-eslint rule `no-empty-object-type` reports `{}`, and `no-wrapper-object-types` reports `Object` and the other wrapper types, for this reason.

## You can store a value, but not read it

This is where `{}` causes trouble in real code. It promises only that a value is not `null` or `undefined`, so the compiler knows of no properties on it. You can assign an object with properties to a `{}`, but then you cannot read any of them:

```console runnable
$ cat > access.ts <<'EOF'
const val: {} = { label: "duck" }
console.log(val.label)
EOF

$ tsc --noEmit access.ts
access.ts(2,17): error TS2339: Property 'label' does not exist on type '{}'.
```

The position `(2,17)` points at `label`. `val` holds `{ label: "duck" }` at runtime, but its type is `{}`, which guarantees no `label`, so `val.label` is `TS2339`. `{}` is wide enough to accept almost anything and promises so little that you can do almost nothing with the value. To use it, you have to narrow it, as you would an `unknown`, so `{}` adds nothing over `unknown` except that it rejects `null` and `undefined`.

## What to use instead

When you are tempted by `{}`, `object` or `Object`, you almost always mean one of three precise types.

For a dictionary with string keys, use `Record<string, unknown>`. It allows any string key and gives each value the type `unknown`, so you narrow a value before you use it:

```console runnable
$ cat > dict.ts <<'EOF'
const dict: Record<string, unknown> = { label: "duck", age: 3 }
const raw = dict.label
if (typeof raw === "string") {
  console.log(raw.toUpperCase())
}
EOF

$ tsc --noEmit dict.ts

$ echo "exit $?"
exit 0

$ node dict.ts
DUCK
```

`tsc` exits with `0`, so unlike `{}`, `dict` lets you read `dict.label`, which has the type `unknown`. A `typeof` check narrows it to a `string` before the call to `.toUpperCase()`, and `node` prints `DUCK`. `Record<string, unknown>` lets you reach the values and makes you check them. It has one limit. A value whose type is an interface is not assignable to `Record<string, unknown>`, because an interface has no implicit index signature, while an object literal or a value whose type is a type alias is assignable.

For a known shape, write an `interface` or a type alias that names the fields. If you know that the value has a `label: string`, say so, and you get checking and autocomplete.

For a value that could be anything, use `unknown`, from the unknown-the-safe-top lesson. It is the accurate top type, and it makes you narrow the value before you use it.

```quiz
id: empty-which-instead
question: "You want to type \"an object used as a string-keyed dictionary whose values you will check before use.\" What fits best?"
options:
  - text: "`Record<string, unknown>`, because it allows any string key and types each value `unknown`, so you narrow before use"
    correct: true
  - "`{}`, because it means an empty object that you can add keys to"
  - "`object`, because it lets you read any property"
  - "`Object`, because it is the built-in dictionary type"
explain: "`Record<string, unknown>` is the dictionary type. It allows any string key and types each value `unknown`, so you must check a value before you use it. `{}` and `Object` accept primitives and let you read no properties, and reading a property from an `object` is `TS2339` as well."
```

```mistakes
- **Reading `{}` as an empty object.** It means any value except `null` and `undefined`. It accepts `42`, `"hi"` and `true`, and it lets you read no properties.
- **Using `{}` or `Object` for some object.** Both accept primitives and guarantee nothing. Use `object` for any non-primitive, or better, a precise type.
- **Typing a dictionary as `object` or `{}`.** You cannot read its keys. Use `Record<string, unknown>`, and narrow the values.
- **Choosing `{}` when you mean `unknown`.** `unknown` is the accurate type for any value, and it forces narrowing. `{}` is `unknown` without `null` and `undefined`, and nothing in its name tells the reader that the value must be narrowed before use.
```

## Practice

```task
id: empty-store-not-read
title: See {} accept a value but reject a read
goal: |
  Work in `~/lab/the-top-and-bottom/empty`. Write `trap.ts` that assigns the object `{ title: "go" }` to a constant typed `{}` and then reads `.title` from it. The compiler rejects the read, because `{}` guarantees no properties, even though the value has one.

  The check runs `tsc --noEmit trap.ts`, and its output must mention `TS2339`.
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/empty
hints:
  - 'Annotate the constant as `{}`, and assign `{ title: "go" }`.'
  - 'Reading `.title` from a value typed `{}` is `TS2339`.'
  - 'The check searches the compiler output for the error code with `grep`.'
checks:
  - name: Reading a property from a {} value is rejected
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
  Work in `~/lab/the-top-and-bottom/empty`. Write `config.ts` with `const settings: Record<string, unknown> = { host: "localhost", port: 8080 }`. Read `settings.port`, narrow it with a `typeof` check for `"number"`, and print it doubled.

  The check looks for `Record<string, unknown>` and `typeof` in the file, and the output of `node config.ts` must be exactly:

  ```
  16160
  ```
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/empty
hints:
  - 'Annotate the object as `Record<string, unknown>`.'
  - '`settings.port` is `unknown`, so check it with `if (typeof p === "number")` before the arithmetic.'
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
