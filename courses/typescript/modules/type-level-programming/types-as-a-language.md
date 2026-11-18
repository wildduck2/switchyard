---
id: types-as-a-language
title: "Types as a language"
summary: "Conditional types branch, mapped types iterate, recursive types loop and template literal types handle strings. Together they are not a pile of unrelated features but one small programming language that runs at compile time and computes types instead of values. This lesson treats the four operators as the `if`, the `for`, the recursion and the string handling of that language, and shows each one computing a concrete type. It also introduces the tool that you use to read any computed type back, the assignability error probe."
minutes: 24
objectives:
  - "See conditional, mapped, recursive and template literal types as one computation language"
  - "Match each operator with its value-level counterpart: a branch, a loop, recursion and a string operation"
  - "Read a computed type back with the assignability error probe"
  - "Compose two type-level functions so that one feeds the other"
  - "Know that this language runs only at compile time and is erased before runtime"
sources:
  - title: "TypeScript Handbook: Creating Types from Types"
    url: https://www.typescriptlang.org/docs/handbook/2/types-from-types.html
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
  - title: "TypeScript Handbook: Mapped Types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
resources:
  - title: "TypeScript Handbook: Template Literal Types"
    url: https://www.typescriptlang.org/docs/handbook/2/template-literal-types.html
    kind: docs
    note: "The string half of the type-level language. This lesson treats a template literal type as the language's string operator, and the handbook chapter is the full reference, including the built-in helpers such as `Uppercase`."
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
    kind: reference
    note: "The `T[K]` lookup is the language's member access. This module uses it to read a property type and a tuple's `\"length\"`. The chapter covers the full syntax, including `T[number]` for the element type of an array."
---

## Four operators, one language

Over the last several modules you met four type operators, one at a time. They are the conditional type `T extends U ? X : Y`, the mapped type `{ [K in Keys]: ... }`, the recursive type that names itself inside its own definition and the template literal type `` `${A}${B}` ``. Taught separately, they look like four unrelated tricks. Together they are a small programming language, one that runs inside the compiler, takes types as input and produces types as output.

To see it, line each operator up against the ordinary construct that it stands in for:

| Value-level code | Type-level operator | What it does |
|------------------|---------------------|--------------|
| `if / else` | `T extends U ? X : Y` | branch on a condition |
| `for` over keys | `{ [K in keyof T]: ... }` | transform each member |
| a recursive function | a type that names itself | loop until a base case |
| string methods | `` `${infer A}${infer B}` `` | take strings apart and build them |
| `obj.prop`, `arr.length` | `T["prop"]`, `T["length"]` | read a member |

The last row is the indexed access type `T[K]`, which reads a member the way `obj.prop` does. This module does not add a new operator. It shows how to compose the ones that you already have into small programs that compute a type, and when not to.

## The `if` of the language

Start with the conditional type as a plain branch. This file defines a type-level `If`, and a type-level `IsString` that gives it a condition:

```console runnable
$ mkdir -p ~/lab/type-level-programming

$ cd ~/lab/type-level-programming

$ cat > lang.ts <<'EOF'
type If<C extends boolean, Then, Else> = C extends true ? Then : Else
type IsString<T> = T extends string ? true : false

type A = If<IsString<"hi">, "yes", "no">
const a: A = "wrong"
EOF

$ tsc --noEmit lang.ts
lang.ts(5,7): error TS2322: Type '"wrong"' is not assignable to type '"yes"'.
```

`IsString<"hi">` evaluated `"hi" extends string ? true : false` and produced `true`. `If<true, "yes", "no">` then evaluated `true extends true ? "yes" : "no"` and produced `"yes"`. So `A` is the literal type `"yes"`, and the error is how you know. The file assigns `"wrong"` to a constant of type `A`, and the message names the type that the compiler expected, `"yes"`. The position `(5,7)` points at `a`, the constant whose type rejects the value.

That technique is the *assignability error probe*, and it is the most useful tool in this module. A computed type cannot be printed, because there is no `console.log` for types. But you can assign a value that the type does not accept and read the expected type in the `TS2322` message. In an editor, hovering over `A` shows the same type, and in a terminal the error is the readout. Every "what did this compute to?" question in the rest of the module is answered this way.

With a number in place of the string, the branch goes the other way:

```console runnable
$ cat > lang2.ts <<'EOF'
type If<C extends boolean, Then, Else> = C extends true ? Then : Else
type IsString<T> = T extends string ? true : false

type B = If<IsString<42>, "yes", "no">
const b: B = "wrong"
EOF

$ tsc --noEmit lang2.ts
lang2.ts(5,7): error TS2322: Type '"wrong"' is not assignable to type '"no"'.
```

`IsString<42>` is `false`, so `If<false, "yes", "no">` is `"no"`. The branch followed the condition, as an `if` does at runtime. The difference is that this branch ran while the compiler checked the file, and nothing of it is left once the types are erased.

```quiz
id: tal-probe
question: "You have a computed type `T` and want to know what it resolved to. What is the assignability error probe?"
options:
  - text: "Assign a value that `T` does not accept, and read the expected type in the `TS2322` message, because the message names the type"
    correct: true
  - "Call `console.log(T)`, because `console.log` prints the type of its argument"
  - "Run `typeof T` at runtime, because `typeof` returns the name of a type"
  - "Add `// @reveal` above the type, because the compiler prints every annotated alias"
explain: "Types are erased before runtime, so there is nothing to print. Assigning a deliberately wrong value makes the compiler state the expected type in the `TS2322` message, and that message is the readout of the computed type."
```

## The `for` of the language

A mapped type is a loop over an object's keys. This one sets every property of a type to `boolean`:

```console runnable
$ cat > mapped.ts <<'EOF'
type Stock = { apples: number; pears: number }
type InStock<T> = { [K in keyof T]: boolean }
type Flags = InStock<Stock>

const f: Flags = { apples: true, pears: 0 }
EOF

$ tsc --noEmit mapped.ts
mapped.ts(5,34): error TS2322: Type 'number' is not assignable to type 'boolean'.
```

`InStock<Stock>` walked `keyof Stock`, which is `"apples"` and then `"pears"`, and set the type of each property to `boolean`, the way a `for` loop would rewrite each entry of a record. The result type is `{ apples: boolean; pears: boolean }`. That is why the position `(5,34)` points at `pears`, and the message says that `number` is not assignable to `boolean`. The loop turned `pears` into a `boolean` property. [[mapped-types]] covers mapped types in full, and here a mapped type is the language's loop.

## The string operator

A template literal type takes strings apart and puts them back together. `Uppercase` is one of the built-in string helpers that work alongside it, and it computes a new string type:

```console runnable
$ cat > loud.ts <<'EOF'
type Loud = Uppercase<"hello">
const l: Loud = "HELLO"
console.log(l)
EOF

$ tsc --noEmit loud.ts

$ echo "exit $?"
exit 0

$ node loud.ts
HELLO
```

`Loud` is the literal type `"HELLO"`, because the compiler uppercased the string in the type system. `tsc` prints nothing and exits with `0`, so the annotation `const l: Loud = "HELLO"` is accepted, and `"hello"` in its place would be `TS2322`. The program then prints the value. A template literal type with `infer`, such as `` `${infer Head}${infer Tail}` ``, does the opposite and takes a string type apart. [[template-literal-types]] covers both directions.

## Composing two type-level functions

A language is useful only if its functions compose, so that the output of one can be the input of another. In this file, `IsString` feeds `If`, and a third type, `Describe`, wraps the two:

```console runnable
$ cat > compose.ts <<'EOF'
type If<C extends boolean, Then, Else> = C extends true ? Then : Else
type IsString<T> = T extends string ? true : false
type Describe<T> = If<IsString<T>, "text", "other">

const d: Describe<"hi"> = "wrong"
EOF

$ tsc --noEmit compose.ts
compose.ts(5,7): error TS2322: Type '"wrong"' is not assignable to type '"text"'.
```

`Describe<"hi">` evaluated `IsString<"hi">` to `true`, passed that into `If` and produced `"text"`, which the error names. That is three type-level functions, nested, with each result passed to the next, as you would compose ordinary functions. All of it is resolved at compile time. The rest of the module works this way, with small named type functions that do one job each, stacked on one another.

```quiz
id: tal-operators
question: "Which value-level construct does a mapped type `{ [K in keyof T]: ... }` correspond to in the type-level language?"
options:
  - text: "A `for` loop over the object's keys, because it produces one new property for each key"
    correct: true
  - "An `if / else` branch, because it chooses one type out of two"
  - "A `try / catch` block, because it handles the keys that fail"
  - "A variable assignment, because it stores a new object type"
explain: "A mapped type iterates over `keyof T` and produces a new property for each key, which is the type-level version of looping over an object's entries. The conditional type is the `if`, recursion is the loop that runs until a base case, and the template literal type is the string operator."
```

```quiz
id: tal-erased
question: "When does this type-level language run, and what remains of it at runtime?"
options:
  - text: "During type checking, and nothing remains at runtime, because the types are erased"
    correct: true
  - "At runtime, because the compiler turns the types into ordinary JavaScript"
  - "Once, when the module is first imported, because an import evaluates the types it brings in"
  - "At build time, and it ships as a lookup table, because the program needs the computed types"
explain: "Type-level computation happens only while the compiler checks the code. Types have no runtime representation, so every computed type is gone from the emitted JavaScript. The language computes types, never values."
```

```mistakes
- **Trying to `console.log` a type.** Types do not exist at runtime, so there is nothing to print. Read a computed type with the assignability error probe: assign a wrong value and read the expected type from `TS2322`.
- **Thinking these are four unrelated features.** Conditional, mapped, recursive and template literal types are one language: branch, loop, recursion and string handling. Learning them as a set is what lets you compose them.
- **Expecting type-level computation to affect runtime behavior.** It only limits what the compiler accepts. The emitted JavaScript is the same whether the types were trivial or elaborate.
- **Writing a type-level program when a plain type would do.** The language can compute a lot, but most code needs a union or an interface, not a computed type. The keeping-it-maintainable lesson shows where the line is.
```

## Practice

```task
id: tal-if-type
title: Build the type-level If and read its result
goal: |
  Work in `~/lab/type-level-programming`. Write `iff.ts` with three types:

  - The branch `type If<C extends boolean, Then, Else> = C extends true ? Then : Else`.
  - The test `type IsNumber<T> = T extends number ? true : false`.
  - The result `type R = If<IsNumber<5>, "num", "not">`.

  Then add `const r: R = "num"` and print `r`. If `If` picks the wrong branch, the constant does not type-check.

  `iff.ts` must type-check under `strict`. The check looks for `extends true ?`, and the output of `node iff.ts` must be exactly:

  ```
  num
  ```
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - '`If` is a conditional type: `C extends true ? Then : Else`.'
  - '`IsNumber<5>` is `true`, so `If<true, "num", "not">` is `"num"`.'
  - 'Print the value with `console.log(r)`.'
checks:
  - name: The file type-checks under strict
    run: cd /home/learner/lab/type-level-programming && tsc --noEmit --strict iff.ts && echo clean
    expect: clean
  - name: It uses a conditional type for If
    run: cd /home/learner/lab/type-level-programming && grep -q 'extends true ?' iff.ts && echo ok
    expect: ok
  - name: It prints the computed branch
    run: cd /home/learner/lab/type-level-programming && node iff.ts
    expect: num
solution: |
  cd ~/lab/type-level-programming
  cat > iff.ts <<'EOF'
  type If<C extends boolean, Then, Else> = C extends true ? Then : Else
  type IsNumber<T> = T extends number ? true : false

  type R = If<IsNumber<5>, "num", "not">
  const r: R = "num"
  console.log(r)
  EOF
  tsc --noEmit --strict iff.ts
  node iff.ts
```

```task
id: tal-reveal
title: Reveal a computed type with the probe
goal: |
  Work in `~/lab/type-level-programming`. Write `reveal.ts` with `type IsString<T> = T extends string ? true : false` and `type Answer = IsString<"duck">`. Then use the probe. Add `const bad: Answer = false`, so that the error message names the type that `Answer` resolved to.

  The check runs `tsc --noEmit reveal.ts`, and its output must contain `Type 'false' is not assignable to type 'true'`.
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - '`IsString<"duck">` resolves to `true`.'
  - 'Assigning `false` to a value typed `Answer` triggers `TS2322`.'
  - 'The check searches the `tsc` output for the message that names the expected type.'
checks:
  - name: The probe reports false is not assignable to true
    run: cd /home/learner/lab/type-level-programming && tsc --noEmit reveal.ts 2>&1 | grep -q "Type 'false' is not assignable to type 'true'" && echo ok
    expect: ok
solution: |
  cd ~/lab/type-level-programming
  cat > reveal.ts <<'EOF'
  type IsString<T> = T extends string ? true : false
  type Answer = IsString<"duck">
  const bad: Answer = false
  EOF
  tsc --noEmit reveal.ts
```
