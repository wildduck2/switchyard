---
id: avoiding-conditional-soup
title: "Avoiding conditional soup"
summary: "A conditional type can encode almost any logic at the type level, which is why it is easy to overuse. A deeply nested chain of `extends ? :` becomes hard to read long before it becomes wrong. This lesson names the types a condition tests so that each line reads in plain words. It replaces a long chain that maps known keys to values with an indexed-access lookup and shows when a mapped type or a different design fits better than a conditional. The goal is type code that a teammate can read."
minutes: 23
objectives:
  - "Name intermediate types instead of inlining long union conditions"
  - "Replace a key-to-value conditional chain with an indexed-access lookup"
  - "Recognize when a conditional type has grown too hard to read"
  - "Choose a mapped type or lookup over a deep conditional when it fits"
  - "Keep type-level logic as plain as the runtime logic you would accept"
sources:
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
resources:
  - title: "TypeScript Handbook: Mapped Types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
    kind: reference
    note: "When a conditional chain transforms every key of an object, a mapped type says the same in one line. [[mapped-types]] covers mapped types."
  - title: "TypeScript Handbook: Type Aliases"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-aliases
    kind: docs
    note: "You name an intermediate type with a type alias. Giving a union or a shape a name before you test it is the cheapest way to make type code readable."
---

## Name what you test

A conditional quickly becomes hard to read when you write a big union inline in the condition. Here the test for a primitive spells out all seven primitive types on one line, and the reader has to parse the whole union before reaching the question:

```text
type Describe<T> =
  T extends string | number | boolean | bigint | symbol | null | undefined
    ? "primitive"
    : T extends unknown[] ? "array" : "object"
```

Give the union a name and the condition reads like a sentence:

```console runnable
$ mkdir -p ~/lab/conditional-types

$ cd ~/lab/conditional-types

$ cat > describe.ts <<'EOF'
type Primitive = string | number | boolean | bigint | symbol | null | undefined
type Describe<T> =
  T extends Primitive ? "primitive" :
  T extends unknown[] ? "array" :
  "object"

const p: Describe<number> = "x"
const a: Describe<string[]> = "x"
const o: Describe<{ id: 1 }> = "x"
EOF

$ tsc --noEmit describe.ts
describe.ts(7,7): error TS2322: Type '"x"' is not assignable to type '"primitive"'.
describe.ts(8,7): error TS2322: Type '"x"' is not assignable to type '"array"'.
describe.ts(9,7): error TS2322: Type '"x"' is not assignable to type '"object"'.
```

The results are what the inline version would give: `Describe<number>` is `"primitive"`, `Describe<string[]>` is `"array"` and `Describe<{ id: 1 }>` is `"object"`. But `T extends Primitive` tells the reader what is being asked without making them decode a seven-member union first. The alias costs one line and makes every use clearer.

```quiz
id: cs-name
question: "Why extract `type Primitive = string | number | ...` instead of inlining the union in the condition?"
options:
  - text: "The condition `T extends Primitive` states what it tests, and the name can be reused"
    correct: true
  - "It changes the resolved type to be more precise"
  - "Inlining a union in a condition is a syntax error"
  - "It makes the conditional distribute differently"
explain: "Naming the union is only for readability and reuse, and the resolved type is the same. `T extends Primitive` states the question, while a seven-member union written inline makes the reader decode it first."
```

## Replace a key-to-value chain with a lookup

A conditional chain that maps a known set of keys to values is a lookup table written as a ladder. Suppose you map each route name to a page title. As a conditional, it looks like this:

```text
type TitleOf<R> =
  R extends "home" ? "Home Page" :
  R extends "about" ? "About Us" :
  R extends "contact" ? "Contact" :
  never
```

The same mapping is clearer as an object type indexed by the key. The data and the lookup are separated, and adding a route is one line in the object:

```console runnable
$ cat > lookup.ts <<'EOF'
type Route = "home" | "about" | "contact"

type TitleOf<R extends Route> = {
  home: "Home Page"
  about: "About Us"
  contact: "Contact"
}[R]

const t: TitleOf<"about"> = "Home Page"
EOF

$ tsc --noEmit lookup.ts
lookup.ts(9,7): error TS2322: Type '"Home Page"' is not assignable to type '"About Us"'.
```

`TitleOf<"about">` is `"About Us"`, read from the object by indexed access, which [[keyof-and-indexed-access]] covers. The object is the mapping, so there is no ladder to walk. When a conditional chain is a fixed table from keys to values, a lookup is almost always the better shape. It reads as data, indexing it with a union of keys gives a union of values, and a key that is not in the table is a type error rather than a silent fall-through to the `never` at the bottom.

## Know when to stop

Conditional types are known for being hard to read, mostly because of chains that should have been something else. Three signs show that a conditional has outgrown its tool:

- It transforms every member of an object. That is the job of a mapped type. If you are writing `keyof` and rebuilding an object key by key inside a conditional, switch to a mapped type, which [[mapped-types]] covers.
- It is a fixed table from keys to values. Use an indexed-access lookup, as above.
- It nests more than about three levels deep, or it repeats the same condition. Extract named helper types for the pieces, the way you would extract a function from a tangled `if`.

A conditional type is the right tool for a real branch on a type that is not known in advance, such as asking whether `T` is a function or whether it extends `Error`. It is the wrong tool as a general programming language for types. Apply the same care you apply to runtime code: when a type expression no longer fits in your head, name its parts or use a clearer construct. Type code is read far more often than it is written.

```mistakes
- **Inlining a long union into a condition.** `T extends string | number | boolean | ...` makes the reader decode the union first. Name it and test `T extends TheName`.
- **Writing a ladder for a fixed map from keys to values.** A conditional chain that returns one literal for each key is a lookup table. Use an object type and indexed access instead.
- **Rebuilding an object inside a conditional.** Transforming every key is a mapped type's job. A conditional that walks `keyof T` is the wrong tool.
- **Nesting five levels deep because it works.** It compiles, but no one can read it. Extract named helper types or rethink the shape well before five levels.
```

## Practice

```task
id: cs-extract-name
title: Tame a soup by naming it
goal: |
  Work in `~/lab/conditional-types`. Write `tame.ts`, which names a union and tests against the name instead of writing the union inline. Define `type Falsy = false | 0 | "" | null | undefined`, then `type IsFalsy<T> = T extends Falsy ? "falsy" : "truthy"`.

  Add two constants that pin down both branches:

  ```
  const a: IsFalsy<0> = "falsy"
  const b: IsFalsy<"hi"> = "truthy"
  ```

  The file must type-check cleanly, so `tsc --noEmit tame.ts && echo clean` prints:

  ```
  clean
  ```
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - 'Name the union first: `type Falsy = false | 0 | "" | null | undefined`.'
  - 'Then the conditional reads `T extends Falsy ? "falsy" : "truthy"`.'
  - 'The literal `0` is a member of `Falsy`, and `"hi"` is not.'
checks:
  - name: The named-union conditional resolves both ways
    run: cd /home/learner/lab/conditional-types && tsc --noEmit tame.ts && echo clean
    expect: clean
  - name: The union is named, not inlined in the condition
    run: cd /home/learner/lab/conditional-types && grep -q 'type Falsy =' tame.ts && grep -q 'T extends Falsy' tame.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/conditional-types
  cat > tame.ts <<'EOF'
  type Falsy = false | 0 | "" | null | undefined
  type IsFalsy<T> = T extends Falsy ? "falsy" : "truthy"

  const a: IsFalsy<0> = "falsy"
  const b: IsFalsy<"hi"> = "truthy"
  EOF
  tsc --noEmit tame.ts
  echo clean
```

```task
id: cs-lookup
title: Turn a chain into a lookup
goal: |
  Still in `~/lab/conditional-types`, replace a conditional chain that maps keys to values with an indexed-access lookup. Write `status.ts` with `type Code = 200 | 404 | 500` and `type StatusText<C extends Code> = { 200: "OK"; 404: "Not Found"; 500: "Error" }[C]`. Name it `StatusText`, not `Text`, because `Text` is a built-in DOM type and the names would clash.

  Add a line `const x: StatusText<404> = "OK"` that stores the wrong text. Run `tsc --noEmit status.ts` and confirm that the lookup resolved `StatusText<404>` to `"Not Found"`:

  ```
  status.ts(3,7): error TS2322: Type '"OK"' is not assignable to type '"Not Found"'.
  ```
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - 'Build an object type keyed by the codes, then index it with `[C]`.'
  - 'No `extends ? :` ladder is needed, because the object is the mapping.'
  - 'Storing `"OK"` in a `StatusText<404>` forces the compiler to print `"Not Found"`.'
checks:
  - name: The lookup maps the code to its text
    run: cd /home/learner/lab/conditional-types && tsc --noEmit status.ts 2>&1 | grep -q "type '\"Not Found\"'" && echo ok
    expect: ok
  - name: It uses an indexed-access lookup, not a conditional chain
    run: cd /home/learner/lab/conditional-types && grep -q '}\[C\]' status.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/conditional-types
  cat > status.ts <<'EOF'
  type Code = 200 | 404 | 500
  type StatusText<C extends Code> = { 200: "OK"; 404: "Not Found"; 500: "Error" }[C]
  const x: StatusText<404> = "OK"
  EOF
  tsc --noEmit status.ts
```
