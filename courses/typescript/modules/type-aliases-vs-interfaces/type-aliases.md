---
id: type-aliases
title: Type aliases
summary: "A type alias gives a name to any type at all — a union, a tuple, a primitive, an object shape, a function — with `type Name = ...`. It creates no new type: the name is a pure synonym the compiler expands on sight, so an alias and the type it names are interchangeable. This lesson writes aliases for the shapes an interface cannot name, reads them back in an emitted declaration file, and shows that an alias is closed: redeclare one and you get a duplicate-identifier error, not a merge."
minutes: 22
objectives:
  - "Name any type with `type Name = ...`"
  - "Alias a union, a tuple and a primitive — shapes an interface cannot name"
  - "Understand that an alias is a synonym, not a new distinct type"
  - "Read aliases back in an emitted `.d.ts` file"
  - "Know that an alias is closed: a second declaration of the same name is an error"
sources:
  - title: "TypeScript Handbook: Type Aliases"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-aliases
  - title: "TypeScript Handbook: Differences Between Type Aliases and Interfaces"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#differences-between-type-aliases-and-interfaces
resources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The chapter that introduces both aliases and interfaces side by side. This lesson is the alias half; the next lesson is interfaces in depth."
  - title: "TypeScript Handbook: Creating Types from Types"
    url: https://www.typescriptlang.org/docs/handbook/2/types-from-types.html
    kind: reference
    note: "Aliases are the names you hang on the type operators in this chapter — unions, intersections, mapped and conditional types. An interface can name none of these, which is the point of the second half of this lesson."
---

## A name for any type

An interface can describe one thing: the shape of an object. A **type alias** is more general — it puts a name on *any* type you can write, with the `type` keyword:

```text
type Name = <any type here>
```

The type on the right can be a primitive, a union, a tuple, an object shape, a function type, or any combination. The name on the left becomes a synonym you can use anywhere a type is expected. Start with the three an interface cannot express — a union, a tuple, and a plain primitive:

```console runnable
$ mkdir -p ~/lab/type-aliases-vs-interfaces/aliases

$ cd ~/lab/type-aliases-vs-interfaces/aliases

$ cat > aliases.ts <<'EOF'
type ID = string | number
type Point = [number, number]
type Age = number

const a: ID = "x7"
const p: Point = [1, 2]
const age: Age = 40
EOF

$ tsc --declaration --emitDeclarationOnly aliases.ts

$ cat aliases.d.ts
type ID = string | number;
type Point = [number, number];
type Age = number;
declare const a: ID;
declare const p: Point;
declare const age: Age;
```

The declaration file shows each alias preserved by name: `ID` is the union `string | number`, `Point` is a fixed two-element tuple, `Age` is the primitive `number`. None of these is an object shape, so none could be an interface. This is the first reason to reach for an alias: it names the types that interfaces cannot.

## An alias is a synonym, not a new type

It is tempting to think `type Age = number` creates a new `Age` type distinct from `number`. It does not. An alias is a pure synonym — the compiler expands it on sight, and the alias is completely interchangeable with the type it names:

```console runnable
$ cat > synonym.ts <<'EOF'
type Age = number

const a: Age = 40
const n: number = a
const b: Age = 100 + a
console.log(n + b)
EOF

$ tsc --noEmit synonym.ts

$ echo "exit $?"
exit 0
```

`a` is typed `Age`, yet it assigns straight to a `number` with no complaint, and a `number` expression assigns straight back to `Age`. There is no conversion and no distinction — `Age` *is* `number`, just spelled differently. This matters: an alias documents intent and saves typing, but it gives you no extra type safety on its own. (The module [[branded-and-nominal-types]] shows the trick for making an alias that the compiler *does* treat as distinct.)

```quiz
id: ta-synonym
question: "Given `type Age = number`, can a value typed `Age` be assigned to a variable typed `number`?"
options:
  - text: "Yes — an alias is a synonym, so `Age` and `number` are interchangeable"
    correct: true
  - "No — `Age` is a new, distinct type"
  - "Only with an `as number` assertion"
  - "Only under `strict`"
explain: "A type alias creates no new type. It is a name the compiler expands to the underlying type, so `Age` and `number` are the same type and assign freely in both directions."
```

## Aliasing object shapes and functions too

An alias is not limited to the shapes an interface cannot express — it can name an object shape or a function type just as well. These two declarations describe the same object:

```console runnable
$ cat > shapes.ts <<'EOF'
type User = { name: string; age: number }
type Greet = (who: string) => string

const u: User = { name: "Ada", age: 40 }
const greet: Greet = (who) => "hi " + who
console.log(greet(u.name))
EOF

$ node shapes.ts
hi Ada
```

`User` names an object shape; `Greet` names a function that takes a string and returns one. Both are things you *could* also write as an interface (an interface can hold a call signature — the module [[functions-as-types]] covers that). When the choice is a plain object shape, alias or interface is largely a style decision, and the "when to use which" lesson later in this module gives the rule of thumb. For anything that is *not* an object shape, the alias is your only option.

## An alias is closed

There is one hard difference to meet now, because it drives the whole comparison with interfaces. An alias name can be declared **once**. Declare the same alias twice and the compiler reports a duplicate identifier — it does not combine them:

```console runnable
$ cat > dup.ts <<'EOF'
type Color = "red"
type Color = "blue"
EOF

$ tsc --noEmit dup.ts
dup.ts(1,6): error TS2300: Duplicate identifier 'Color'.
dup.ts(2,6): error TS2300: Duplicate identifier 'Color'.
```

Both lines are flagged with `TS2300`. An alias is **closed**: its definition is complete at the point you write it, and nothing can reopen it to add more. Interfaces are the opposite — two interfaces of the same name silently merge into one, which is the subject of the declaration-merging lesson ahead. That single behavioural difference is the backbone of choosing between the two.

```mistakes
- **Thinking an alias creates a distinct type.** `type Age = number` is just a name for `number`; the two assign freely. Use the branding trick in [[branded-and-nominal-types]] if you need a type the compiler keeps separate.
- **Trying to make an interface name a union.** `interface ID = string | number` is a syntax error — interfaces describe object shapes only. Use `type ID = string | number`.
- **Redeclaring an alias to "add to it."** A second `type X = ...` is a `TS2300` duplicate identifier, not a merge. If you want a name that accumulates members across declarations, that is an interface.
- **Expecting an alias to add runtime cost.** An alias is erased entirely; it exists only at compile time and emits no code.
```

## Practice

```task
id: ta-name-the-shapes
title: Name three shapes an interface cannot
goal: |
  Work in `~/lab/type-aliases-vs-interfaces/aliases`. Write `kinds.ts` with three aliases: `Status` for the union `"on" | "off"`, `Pair` for the tuple `[string, number]`, and `Count` for the primitive `number`. Declare one `const` of each (`s`, `p`, `c`) with real values, then emit a declaration file.

  Confirm the compiler kept all three aliases by name in `kinds.d.ts` — `Status` as the union, `Pair` as the tuple, `Count` as `number`.
setup: |
  mkdir -p /home/learner/lab/type-aliases-vs-interfaces/aliases
hints:
  - 'A union alias: `type Status = "on" | "off"`.'
  - 'A tuple alias: `type Pair = [string, number]`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly kinds.ts` and read `kinds.d.ts`.'
checks:
  - name: The declaration preserves the union alias
    run: cd /home/learner/lab/type-aliases-vs-interfaces/aliases && tsc --declaration --emitDeclarationOnly kinds.ts && grep -qE 'type Status = "on" \| "off"' kinds.d.ts && echo ok
    expect: ok
  - name: The declaration preserves the tuple and primitive aliases
    run: cd /home/learner/lab/type-aliases-vs-interfaces/aliases && grep -qE 'type Pair = \[string, number\]' kinds.d.ts && grep -qE 'type Count = number' kinds.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/type-aliases-vs-interfaces/aliases
  cat > kinds.ts <<'EOF'
  type Status = "on" | "off"
  type Pair = [string, number]
  type Count = number

  const s: Status = "on"
  const p: Pair = ["x", 1]
  const c: Count = 5
  EOF
  tsc --declaration --emitDeclarationOnly kinds.ts
  cat kinds.d.ts
```

```task
id: ta-closed-alias
title: Watch an alias refuse to reopen
goal: |
  Still in `~/lab/type-aliases-vs-interfaces/aliases`, write `closed.ts` that declares `type Shape = { sides: number }` and then, on a second line, declares `type Shape = { color: string }` again with the same name.

  Run `tsc --noEmit closed.ts` and confirm it reports `TS2300` (Duplicate identifier) — proof that an alias is closed and does not merge.
setup: |
  mkdir -p /home/learner/lab/type-aliases-vs-interfaces/aliases
hints:
  - 'Write two `type Shape = ...` lines with different bodies.'
  - 'The error you want is `TS2300`, reported on both declarations.'
  - 'Pipe through grep: `tsc --noEmit closed.ts 2>&1 | grep -q TS2300`.'
checks:
  - name: Redeclaring the alias is a duplicate-identifier error
    run: cd /home/learner/lab/type-aliases-vs-interfaces/aliases && tsc --noEmit closed.ts 2>&1 | grep -q "TS2300" && echo caught
    expect: caught
solution: |
  cd ~/lab/type-aliases-vs-interfaces/aliases
  cat > closed.ts <<'EOF'
  type Shape = { sides: number }
  type Shape = { color: string }
  EOF
  tsc --noEmit closed.ts
```
