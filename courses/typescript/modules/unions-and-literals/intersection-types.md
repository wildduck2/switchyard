---
id: intersection-types
title: Intersection types
summary: "Where a union `A | B` says a value is one of two types, an intersection `A & B` says it is both at once — it has every member of A and every member of B. For object types this is how you compose shapes: `Named & Aged` is an object that has a name and an age, and a value of that type must satisfy both halves. This lesson builds intersections of object types, shows the error when a value is missing a required half, and covers the one surprise — what happens when the two halves declare the same property with incompatible types."
minutes: 20
objectives:
  - "Combine object types with `&` so a value must satisfy every part"
  - "See that an intersection requires all members of all its parts"
  - "Read the TS2322 error when a required member is missing"
  - "Know that a property typed two incompatible ways becomes `never`"
sources:
  - title: "TypeScript Handbook: Intersection Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#intersection-types
  - title: "TypeScript Handbook: Combining types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
  - title: "MDN: Object"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object
resources:
  - title: "TypeScript Handbook: Interfaces vs Intersections"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#differences-between-type-aliases-and-interfaces
    kind: docs
    note: "Extending an interface and intersecting a type alias both compose shapes; this section compares the two, and the module [[type-aliases-vs-interfaces]] takes it further."
  - title: "TypeScript Handbook: The never type"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#the-never-type
    kind: reference
    note: "The bottom type a conflicting intersection member collapses to — the subject of the last lesson of this module."
---

## Both at once

An **intersection type** combines several types with `&`, producing a type that has everything from all of them. For object types the meaning is concrete and useful: `A & B` is an object with every property of `A` and every property of `B`. You use it to build a shape out of smaller named pieces:

```console runnable
$ mkdir -p ~/lab/unions-and-literals/intersection-types

$ cd ~/lab/unions-and-literals/intersection-types

$ cat > person.ts <<'EOF'
type Named = { name: string }
type Aged = { age: number }
type Person = Named & Aged
const p: Person = { name: "Ada", age: 36 }
console.log(p.name, p.age)
EOF

$ node person.ts
Ada 36
```

`Person` is `Named & Aged` — an object that has both a `name` and an `age`. The value `{ name: "Ada", age: 36 }` satisfies both halves, so it is a valid `Person`, and both properties are available on `p`. This is composition: define small shapes once, then intersect them into the larger shapes a program needs. It is the type-alias counterpart to extending an interface, which the module [[type-aliases-vs-interfaces]] compares head to head.

Read `&` as "and", and `|` as "or". A `Named | Aged` would be a value that is *either* named *or* aged, giving you access only to what they share (nothing, here). A `Named & Aged` is a value that is *both*, giving you access to everything. They are opposites, and mixing them up is a common early error.

## Every part is required

Because an intersection demands all members of all its parts, leaving one out is an error. A `Person` without an `age` is not a `Person`:

```console runnable
$ cat > missing.ts <<'EOF'
type Named = { name: string }
type Aged = { age: number }
type Person = Named & Aged
const bad: Person = { name: "Ada" }
EOF

$ tsc --noEmit missing.ts
missing.ts(4,7): error TS2322: Type '{ name: string; }' is not assignable to type 'Person'.
  Property 'age' is missing in type '{ name: string; }' but required in type 'Aged'.
```

The compiler reports `TS2322` and, on the second line, tells you exactly what is wrong: `age` is missing, and it is required by the `Aged` half of the intersection. This is the safety the intersection buys you — you cannot accidentally build a half-formed object and pass it where the whole shape is expected.

```quiz
id: it-and-not-or
question: "A value is typed `Named & Aged`, where `Named` has `name` and `Aged` has `age`. What must it have?"
options:
  - text: "Both `name` and `age`"
    correct: true
  - "Either `name` or `age`"
  - "Only `name`"
  - "Only the properties they share"
explain: "An intersection `A & B` requires every member of both parts. `Named & Aged` must have `name` and `age`. A union `Named | Aged` would be the 'either' case — and you would get access only to shared members, which is the opposite trade-off."
```

## When two halves conflict

Here is the surprise. What if both halves declare the same property, with types that cannot overlap? An intersection asks the property to be *both* types at once — and when no value can be both, the property's type becomes `never`, the type with no values at all:

```console runnable
$ cat > conflict.ts <<'EOF'
type Conflict = { x: number } & { x: string }
declare const c: Conflict
const v = c.x
EOF

$ tsc --declaration --emitDeclarationOnly conflict.ts

$ cat conflict.d.ts
type Conflict = {
    x: number;
} & {
    x: string;
};
declare const c: Conflict;
declare const v: never;
```

The alias `Conflict` keeps its written form in the declaration, but look at `v`: reading `c.x` gives a value typed `never`. The intersection asked `x` to be a `number` *and* a `string` simultaneously, and nothing is both, so the type collapses to `never` — no value can satisfy it. You cannot construct a `Conflict` with a real `x` at all. This is not usually what you want; it is a signal that two shapes you intersected disagree about a field. The last lesson of this module is all about `never` — where it comes from and how to use it deliberately.

```mistakes
- **Reading `&` as "or".** `A & B` is *both*; `A | B` is *either*. The ampersand composes shapes; the bar offers a choice.
- **Expecting an intersection to pick one half's type for a shared field.** When `{ x: number } & { x: string }` clash, `x` becomes `never`, not `number` or `string`. Redesign the shapes so they agree.
- **Building a partial object for an intersection.** Every part's required members must be present. A missing one is TS2322, naming the part that wanted it.
- **Reaching for an intersection when a union is meant.** "A value that is a cat or a dog" is a union; "a value that is both draggable and resizable" is an intersection.
```

## Practice

```task
id: it-compose-shape
title: Compose a shape from two parts
goal: |
  Work in `~/lab/unions-and-literals/intersection-types`. Write `account.ts` with `type HasId = { id: number }` and `type HasName = { name: string }`, intersect them into `type Account = HasId & HasName`, build a value with both fields, and print `id` and `name`:

  ```
  7 ada
  ```
setup: |
  mkdir -p /home/learner/lab/unions-and-literals/intersection-types
hints:
  - 'Intersect with `type Account = HasId & HasName`.'
  - 'The value needs both `id` and `name`.'
  - 'Print `a.id` then `a.name` in one `console.log`.'
checks:
  - name: The composed shape carries both fields
    run: cd /home/learner/lab/unions-and-literals/intersection-types && node account.ts
    expect: '7 ada'
solution: |
  cd ~/lab/unions-and-literals/intersection-types
  cat > account.ts <<'EOF'
  type HasId = { id: number }
  type HasName = { name: string }
  type Account = HasId & HasName
  const a: Account = { id: 7, name: "ada" }
  console.log(a.id, a.name)
  EOF
  node account.ts
```

```task
id: it-catch-missing
title: Let the intersection catch a missing half
goal: |
  Still in `~/lab/unions-and-literals/intersection-types`, write `partial.ts` that defines the same `HasId & HasName` intersection but builds a value with only `id` (no `name`). Run `tsc --noEmit partial.ts`, capture the output into `err.txt`, and confirm `TS2322` — the intersection refusing a half-formed value.
setup: |
  mkdir -p /home/learner/lab/unions-and-literals/intersection-types
hints:
  - 'Reuse `type Account = HasId & HasName`.'
  - 'Build `const a: Account = { id: 7 }` — leave out `name`.'
  - 'Capture both streams: `tsc --noEmit partial.ts > err.txt 2>&1`.'
checks:
  - name: The missing half was rejected
    run: cd /home/learner/lab/unions-and-literals/intersection-types && grep -q 'TS2322' err.txt && echo ok
    expect: ok
solution: |
  cd ~/lab/unions-and-literals/intersection-types
  cat > partial.ts <<'EOF'
  type HasId = { id: number }
  type HasName = { name: string }
  type Account = HasId & HasName
  const a: Account = { id: 7 }
  EOF
  tsc --noEmit partial.ts > err.txt 2>&1 || true
  cat err.txt
```
