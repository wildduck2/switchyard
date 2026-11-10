---
id: types-as-a-language
title: "Types as a language"
summary: "Everything you have learned in this part — conditional types that branch, mapped types that iterate, recursive types that loop, template literal types that manipulate strings — is not a pile of unrelated features but one small programming language that runs at compile time and computes types instead of values. This lesson reframes those four operators as the `if`, the `for`, the recursion and the string handling of that language, shows each one computing a concrete type, and establishes the single tool you use to read any computed type back: the assignability error probe."
minutes: 24
objectives:
  - "See conditional, mapped, recursive and template literal types as one computation language"
  - "Map each operator to its value-level counterpart: branch, loop, recursion, string op"
  - "Read a computed type back with the assignability error probe"
  - "Compose two type-level functions so one feeds the other"
  - "Know that this language runs only at compile time and erases before runtime"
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
    note: "The string-manipulation half of the type-level language. This lesson treats a template literal type as the language's string operator; the handbook chapter is the full reference."
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
    kind: reference
    note: "The `T[K]` lookup — used here to read a tuple's `\"length\"` and an object's property type — is the language's member-access operator. The chapter covers the full `T[K]` syntax."
---

## Four operators, one language

Over the last several modules you met four type operators, one at a time: the **conditional type** `T extends U ? X : Y`, the **mapped type** `{ [K in Keys]: ... }`, the **recursive type** that names itself inside its own definition, and the **template literal type** `` `${A}${B}` ``. Taught separately they look like four unrelated tricks. They are not. Together they are a small, complete programming language — one that runs inside the compiler, takes types as input, and produces types as output.

The trick to seeing it is to line each operator up against the ordinary programming construct it stands in for:

| Value-level code | Type-level operator | What it does |
|------------------|---------------------|--------------|
| `if / else` | `T extends U ? X : Y` | branch on a condition |
| `for` over keys | `{ [K in keyof T]: ... }` | transform each member |
| a recursive function | a type that names itself | loop until a base case |
| string methods | `` `${infer A}${infer B}` `` | take strings apart and build them |
| `obj.prop`, `arr.length` | `T["prop"]`, `T["length"]` | read a member |

This module does not add a new operator. It shows you how to **compose** the five you already have into small programs that compute a type, and — just as important — when not to.

## The `if` of the language

Start with the conditional type as a plain branch. Here is a type-level `If`, and a type-level `IsString` to feed it a condition:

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

Read what happened. `IsString<"hi">` took the branch `"hi" extends string ? true : false` and produced `true`. `If<true, "yes", "no">` then took `true extends true ? "yes" : "no"` and produced `"yes"`. So `A` is the literal type `"yes"` — and the only reason we know that is the error: we deliberately assigned `"wrong"` to a value of type `A`, and the compiler told us the expected type was `"yes"`.

That is the **assignability error probe**, and it is the single most useful tool in this module. A computed type has no `console.log`; you cannot print it. But you can assign a value the type does not accept and read the expected type out of the `TS2322` message. Every "what did this compute to?" question in the rest of the module is answered this way.

Feed `IsString` a number and the branch goes the other way:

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

`IsString<42>` is `false`, so `If<false, "yes", "no">` is `"no"`. The condition changed, the branch changed, exactly as an `if` would at runtime — except this ran while the file was being type-checked, and nothing is left of it once the types are erased.

```quiz
id: tal-probe
question: "You have a computed type `T` and want to know what it resolved to. What is the assignability error probe?"
options:
  - text: "Assign a value the type will not accept, e.g. `const x: T = 0`, and read the expected type out of the `TS2322` error message"
    correct: true
  - "Call `console.log(T)` to print the type"
  - "Run `typeof T` at runtime"
  - "Add `// @reveal` above the type"
explain: "Types are erased before runtime, so there is nothing to print. Assigning a deliberately wrong value makes the compiler state the expected type in the `TS2322` message — that message is the readout of the computed type."
```

## The `for` of the language

A mapped type is a loop over an object's keys. Here one rewrites every property of a type to `boolean`:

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

`InStock<Stock>` walked `keyof Stock` — `"apples"` then `"pears"` — and set each property's type to `boolean`, the way a `for` loop would rewrite each entry of a record. The result type is `{ apples: boolean; pears: boolean }`, which is why assigning `0` to `pears` is rejected: the loop turned it into a `boolean` slot. The module [[mapped-types]] is the full treatment; here it is simply the language's iteration construct.

## The string operator

A template literal type takes strings apart and puts them back together. `Uppercase` is one of the built-in string helpers, and it genuinely computes:

```console runnable
$ cat > loud.ts <<'EOF'
type Loud = Uppercase<"hello">
const l = "HELLO" as Loud
console.log(l)
EOF

$ node loud.ts
HELLO
```

`Loud` is the literal type `"HELLO"` — the compiler uppercased the string *in the type system*. The value side just confirms it: `"HELLO" as Loud` is accepted, and the program prints it. Taking a string type apart with `` `${infer Head}${infer Tail}` `` is the same operator running in reverse, and [[template-literal-types]] covers both directions.

## Composing two type-level functions

A language is only useful if its functions compose — if one's output can be another's input. They do. Here `IsString` feeds `If`, and the whole thing is itself wrapped in a named function `Describe`:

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

`Describe<"hi">` evaluated `IsString<"hi">` to `true`, passed that into `If`, and produced `"text"`. Three type-level functions, nested, each one's result flowing into the next — exactly how you compose ordinary functions, resolved entirely at compile time. That composition is the whole game for the rest of the module: small, named, single-purpose type functions, stacked.

```quiz
id: tal-operators
question: "Which value-level construct does a mapped type `{ [K in keyof T]: ... }` correspond to in the type-level language?"
options:
  - text: "A loop that transforms each member — like a `for` over the object's keys"
    correct: true
  - "An `if / else` branch"
  - "A `try / catch` block"
  - "A variable assignment"
explain: "A mapped type iterates over `keyof T` and produces a new property for each key, which is the type-level equivalent of looping over an object's entries. The conditional type is the `if`; recursion is the loop-until-done; the template literal type is the string operator."
```

```quiz
id: tal-erased
question: "When does this type-level language run, and what remains of it at runtime?"
options:
  - text: "It runs during type-checking (compile time); nothing remains at runtime — the types are erased"
    correct: true
  - "It runs at runtime, like ordinary JavaScript"
  - "It runs once when the module is first imported"
  - "It is compiled into a lookup table shipped with the program"
explain: "Type-level computation happens only while the compiler checks the code. Types carry no runtime representation, so every computed type vanishes in the emitted JavaScript. The language computes *types*, never values."
```

```mistakes
- **Trying to `console.log` a type.** Types do not exist at runtime, so there is nothing to print. Read a computed type with the assignability error probe — assign a wrong value and read the expected type from `TS2322`.
- **Thinking these are four unrelated features.** Conditional, mapped, recursive and template literal types are one language: branch, loop, recursion and string handling. Learning them as a set is what lets you compose them.
- **Expecting type-level computation to affect runtime behaviour.** It only constrains what the compiler accepts. The emitted JavaScript is the same whether the types were trivial or elaborate.
- **Reaching for a type-level program when a plain type would do.** The language is powerful, but most code needs a union or an interface, not a computed type. Later lessons in this module show where the line is.
```

## Practice

```task
id: tal-if-type
title: Build the type-level If and read its result
goal: |
  Work in `~/lab/type-level-programming`. Write `iff.ts` with `type If<C extends boolean, Then, Else> = C extends true ? Then : Else` and `type IsNumber<T> = T extends number ? true : false`. Then define `type R = If<IsNumber<5>, "num", "not">` and prove it computed to `"num"` by assigning it to a value and printing it:

  ```
  num
  ```

  Assign `const r: R = "num"` — if your `If` is wrong, this line will not type-check.
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - '`If` is a conditional type: `C extends true ? Then : Else`.'
  - '`IsNumber<5>` is `true`, so `If<true, "num", "not">` is `"num"`.'
  - 'Print the value with `console.log(r)`.'
checks:
  - name: The file type-checks cleanly under strict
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
  Still in `~/lab/type-level-programming`, write `reveal.ts` with `type IsString<T> = T extends string ? true : false` and `type Answer = IsString<"duck">`. Then deliberately trigger the assignability error probe: add `const bad: Answer = false` and confirm the compiler reports that `false` is not assignable to the computed type.

  The point is the error message — it names the type `Answer` resolved to.
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - '`IsString<"duck">` resolves to `true`.'
  - 'Assigning `false` to a value typed `Answer` triggers `TS2322`.'
  - 'The check greps the error output for the expected-type name.'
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
