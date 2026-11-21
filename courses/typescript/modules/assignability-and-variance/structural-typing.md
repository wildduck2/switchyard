---
id: structural-typing
title: Structural typing
summary: "TypeScript decides whether one type fits another by comparing their members, not their names. If a value has the members that the target requires, it fits, even when the two types were declared separately and never mention each other. This is structural typing, the main rule behind assignability in TypeScript. This lesson assigns values between two unrelated interfaces, uses a class instance as an interface that the class never names and reads the error for a value that is missing a required member."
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
    note: "The handbook chapter on object types. It covers the kinds of members that the structural comparison checks, such as optional and `readonly` properties and index signatures."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: reference
    note: "The introduction to interfaces and type aliases. It shows that giving a type a name does not change which values it accepts, because a name in TypeScript only labels a set of members."
---

## A value fits a shape, not a name

In some languages, a value belongs to a type only if it was declared with that type's name. A `Dog` is a `Dog` because the code said `class Dog`, and nothing else is a `Dog`, however similar it is. That is *nominal* typing, the rule in Java and C#.

TypeScript works the other way. A value fits a type when it has the members that the type requires, with the same property names and compatible types. The names of the two types do not matter, and only their members are compared. This is *structural* typing, which is sometimes called duck typing.

Here are two interfaces that were declared separately and never mention each other. A value of one is accepted as the other:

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

`tsc` prints nothing, so the assignment `const p: Point = c` type-checks, even though `c` is a `Coord`. The compiler compared the members of the two types. `Coord` has `x: number` and `y: number`, which is what `Point` requires, so the assignment is accepted, and the program prints both coordinates. In a nominal language, this would be an error, because a `Coord` is not a `Point`. In TypeScript, the names are only labels, and the members decide what fits.

## A class satisfies an interface it never names

By the same rule, a class instance can satisfy an interface even when the class declaration has no `implements`:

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

`Dog` never mentions `Named`, and it has an extra `bark` method that `Named` does not declare. Neither matters. A `Dog` instance has `name: string`, which is everything that `Named` requires, so the assignment is allowed, and the program prints `Rex`. The compiler ignores the extra method, because a value may have more members than the target asks for. The exception is a fresh object literal, which the fresh-object-literals lesson covers.

```quiz
id: struct-rule
question: "Two interfaces `A` and `B` are declared separately with identical members. Can a value typed `A` be assigned to a variable typed `B`?"
options:
  - text: "Yes, because TypeScript compares members, not names"
    correct: true
  - "No, because types with different names never match"
  - "Only if one interface `extends` the other, which links the two names"
  - "Only with a type assertion, because the compiler does not compare separate interfaces"
explain: "TypeScript is structurally typed. Assignability is decided by comparing the members of the two types, not their declared names. Identical shapes accept each other with no `extends` and no assertion."
```

## When the shape is missing a member

Structural typing still checks every member that the target requires. If the value is missing one, the types do not match, and the compiler rejects the value. Leave out `y`:

```console runnable
$ cat > missing.ts <<'EOF'
interface Point { x: number; y: number }
const bad: Point = { x: 1 }
EOF

$ tsc --noEmit missing.ts
missing.ts(2,7): error TS2741: Property 'y' is missing in type '{ x: number; }' but required in type 'Point'.
```

`TS2741` names the problem. The value's type is `{ x: number; }`. `Point` requires `y`, and the value has no `y`. The position `(2,7)` points at `bad`, the variable that receives the value. A value with more members than the target requires fits, but a value with fewer does not. To fit, a value needs at least every member that the target requires.

```mistakes
- **Expecting `implements` to be required.** A class does not need `implements Named` to be usable as a `Named`. If the members match, the instance fits. `implements` asks the compiler to check the class against the interface where the class is declared, and it changes nothing where an instance is used.
- **Thinking that two types with the same members are incompatible because their names differ.** Names are labels. `Point` and `Coord` with the same members are assignable to each other.
- **Reading `TS2741` as a wrong type when it means a missing property.** The fix is to add the named member, not to add a type assertion. An assertion here would hide a real gap.
- **Assuming that extra properties are always allowed.** They are allowed when the value comes from a variable, but a fresh object literal that is assigned directly to a typed variable is checked for excess properties, as the fresh-object-literals lesson shows.
```

## Practice

```task
id: struct-interchangeable
title: Prove two shapes are interchangeable
goal: |
  Work in `~/lab/assignability-and-variance/structural`. Write `shapes.ts` with two separate interfaces, `Meters` and `Length`, and give each one the single member `value: number`. Then declare a constant `const m: Meters = { value: 5 }` and a constant `const l: Length = m` with no type assertion, and print `l.value`.

  The file must type-check with `tsc --noEmit`, and the output must be exactly:

  ```
  5
  ```
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/structural
hints:
  - 'Declare both interfaces with the same single member `value: number`.'
  - 'Assign `const l: Length = m` directly, without `as`, because the members match.'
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
  Still in `~/lab/assignability-and-variance/structural`, write `gap.ts` with an interface `User { id: number; name: string }` and a constant `const u: User = { id: 1 }` that leaves out `name` on purpose. Run `tsc --noEmit gap.ts`, and confirm that the compiler rejects the constant with `TS2741` and names the missing `name`.

  The check runs `tsc --noEmit gap.ts`, and its output must mention `TS2741`.
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/structural
hints:
  - 'Give `User` two required members, and leave one out of the value.'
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
