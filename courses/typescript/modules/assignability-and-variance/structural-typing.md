---
id: structural-typing
title: Structural typing
summary: "TypeScript decides whether one type fits another by comparing their shapes, not their names — if a value has the members the target requires, it fits, even if the two types were declared independently and never mention each other. This is structural typing, and it is the single rule underneath every assignability question in the language. This lesson shows two unrelated interfaces accepting each other's values, a class instance satisfying an interface it was never told about, and the error you get when a shape is missing a required member."
minutes: 24
objectives:
  - "State the structural rule: a value fits a type when its shape has the required members"
  - "Assign a value between two independently declared types with the same shape"
  - "Satisfy an interface with a class instance that never names it"
  - "Contrast structural typing with the nominal typing of Java and C#"
  - "Read the `TS2741` error for a missing required property"
sources:
  - title: "TypeScript Handbook: Type Compatibility"
    url: https://www.typescriptlang.org/docs/handbook/type-compatibility.html
  - title: "TypeScript Handbook: TypeScript for Java/C# Programmers"
    url: https://www.typescriptlang.org/docs/handbook/typescript-in-5-minutes-oop.html
resources:
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
    kind: docs
    note: "The chapter on object types, whose every compatibility example rests on the structural rule this lesson states. Read it for the full range of object members — optional, readonly, index signatures — that the shape comparison walks."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: reference
    note: "The introduction to interfaces and type aliases. Useful background for why naming a type changes nothing about what it accepts — a name in TypeScript is a label on a shape, not an identity."
---

## A value fits a shape, not a name

In some languages a value belongs to a type only if it was *declared* with that type's name — a `Dog` is a `Dog` because the code said `class Dog`, and nothing else is a `Dog` no matter how similar. That is **nominal** typing, the rule in Java and C#.

TypeScript does the opposite. A value fits a type when it **has the members that type requires** — the same property names, with compatible types. The names of the two types are irrelevant; only their shapes are compared. This is **structural** typing, sometimes called duck typing: if it has the shape of a duck, it is a duck, whoever built it.

Watch two interfaces that were declared separately, share no ancestor, and never mention each other turn out to be completely interchangeable:

```console runnable
$ mkdir -p ~/lab/assignability-and-variance/structural

$ cd ~/lab/assignability-and-variance/structural

$ cat > struct.ts <<'EOF'
interface Point { x: number; y: number }
interface Coord { x: number; y: number }
const c: Coord = { x: 1, y: 2 }
const p: Point = c
console.log(p.x, p.y)
EOF

$ tsc --noEmit struct.ts

$ node struct.ts
1 2
```

`tsc` is silent — the assignment `const p: Point = c` type-checks even though `c` is a `Coord`. The compiler compared the two shapes, saw that `Coord` has an `x: number` and a `y: number` and that is exactly what `Point` requires, and accepted it. In a nominal language this would be an error: a `Coord` is not a `Point`. In TypeScript the declared names are just labels; the shape is the type.

## A class satisfies an interface it never names

The same rule means a class instance can satisfy an interface without the class saying `implements`. If the shape fits, it fits:

```console runnable
$ cat > structclass.ts <<'EOF'
interface Named { name: string }
class Dog { name = "Rex"; bark() { return "woof" } }
const n: Named = new Dog()
console.log(n.name)
EOF

$ tsc --noEmit structclass.ts

$ node structclass.ts
Rex
```

`Dog` never mentions `Named`, and it carries an extra `bark` method `Named` knows nothing about. None of that matters: a `Dog` instance has a `name: string`, which is everything `Named` requires, so the assignment is allowed. The extra method is simply ignored — a value is allowed to have *more* than the target asks for. (The one place extra members are rejected is a fresh object literal, which has its own lesson later in this module.)

```quiz
id: struct-rule
question: "Two interfaces `A` and `B` are declared separately with identical members. Can a value typed `A` be assigned to a variable typed `B`?"
options:
  - text: "Yes — TypeScript compares shapes, not names, so identical shapes are interchangeable"
    correct: true
  - "No — they are different named types, so the assignment is a type error"
  - "Only if one interface `extends` the other"
  - "Only if you use a type assertion"
explain: "TypeScript is structurally typed. Assignability is decided by comparing the members of the two types, not their declared names. Identical shapes accept each other with no `extends` and no assertion."
```

## When the shape is missing a member

Structural typing is not permissive — it is exact about what the target *requires*. If the value is missing a required member, the shapes do not match and the compiler rejects it. Leave off `y`:

```console runnable
$ cat > missing.ts <<'EOF'
interface Point { x: number; y: number }
const bad: Point = { x: 1 }
EOF

$ tsc --noEmit missing.ts
missing.ts(2,7): error TS2741: Property 'y' is missing in type '{ x: number; }' but required in type 'Point'.
```

`TS2741` names exactly what is wrong: the value's type is `{ x: number; }`, `Point` requires a `y`, and it is not there. The structural rule cuts both ways — a shape with *more* than required is fine, but a shape with *less* than required is not. "Fits" means "has at least everything the target needs."

```mistakes
- **Expecting `implements` to be required.** A class does not need to declare `implements Named` to be usable as a `Named`. If the shape matches, it matches. `implements` only asks the compiler to *check* the class against the interface as you write it; it adds nothing at the use site.
- **Thinking two identically shaped types are incompatible because they have different names.** Names are labels. `Point` and `Coord` with the same members are mutually assignable.
- **Reading `TS2741` as "wrong type" when it means "missing property".** The fix is to add the named member, not to cast. A cast here would hide a real gap.
- **Assuming extra properties are always allowed.** They are allowed when the value flows through a variable, but a *fresh object literal* assigned directly to a typed slot is checked for excess properties — covered later in this module.
```

## Practice

```task
id: struct-interchangeable
title: Prove two shapes are interchangeable
goal: |
  Work in `~/lab/assignability-and-variance/structural`. Write `shapes.ts` that declares two separate interfaces, `Meters` and `Length`, each with a single member `value: number`. Create a `const m: Meters = { value: 5 }`, assign it to a `const l: Length = m` with no assertion, and print `l.value`.

  The file must type-check with a bare `tsc --noEmit`, and running it must print exactly:

  ```
  5
  ```
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/structural
hints:
  - 'Declare both interfaces with the same single member `value: number`.'
  - 'Assign `const l: Length = m` directly — no `as`, because the shapes match.'
  - 'Print with `console.log(l.value)`.'
checks:
  - name: The cross-assignment type-checks
    run: cd /home/learner/lab/assignability-and-variance/structural && tsc --noEmit shapes.ts && echo clean
    expect: clean
  - name: Running it prints the value through the second type
    run: cd /home/learner/lab/assignability-and-variance/structural && node shapes.ts
    expect: '5'
solution: |
  cd ~/lab/assignability-and-variance/structural
  cat > shapes.ts <<'EOF'
  interface Meters { value: number }
  interface Length { value: number }
  const m: Meters = { value: 5 }
  const l: Length = m
  console.log(l.value)
  EOF
  node shapes.ts
```

```task
id: struct-missing
title: Trigger and read a missing-property error
goal: |
  Still in `~/lab/assignability-and-variance/structural`, write `gap.ts` with an interface `User { id: number; name: string }` and a `const u: User = { id: 1 }` that deliberately omits `name`. Confirm the compiler rejects it with `TS2741`, naming the missing `name`.

  Capture the error by running `tsc --noEmit gap.ts` — it must mention `TS2741`.
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/structural
hints:
  - 'Give `User` two required members, then leave one out of the value.'
  - 'A missing required property is `TS2741`, not `TS2322`.'
  - 'The error names the property that is missing.'
checks:
  - name: The missing property is reported as TS2741
    run: cd /home/learner/lab/assignability-and-variance/structural && tsc --noEmit gap.ts 2>&1 | grep -q 'TS2741' && echo found
    expect: found
solution: |
  cd ~/lab/assignability-and-variance/structural
  cat > gap.ts <<'EOF'
  interface User { id: number; name: string }
  const u: User = { id: 1 }
  EOF
  tsc --noEmit gap.ts
```
