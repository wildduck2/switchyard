---
id: extends-vs-intersection
title: extends versus intersection
summary: "Combining shapes has two spellings, an interface's `extends` clause and an alias's `&` intersection. When the shapes agree they produce the same combined type, but they differ on a conflict. `extends` with an incompatible property is rejected at the declaration with `TS2430`, so the compiler tells you the interface is wrong where you wrote it. An intersection with the same conflict is accepted with no error. It makes the property `never`, and the error appears only later, when you try to give the property a value. This lesson builds both, compares the results, and triggers each conflict error so you can see where and when it fires."
minutes: 24
objectives:
  - "Combine object shapes with interface `extends` and with an `&` intersection"
  - "See both produce the same shape when the members agree"
  - "Read the `TS2430` error `extends` gives on a conflicting property"
  - "Watch an intersection turn a conflict into `never` and fail only on assignment"
  - "Prefer the combination that reports a mistake where you make it"
sources:
  - title: "TypeScript Handbook: Intersection Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#intersection-types
  - title: "TypeScript Handbook: Extending Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#extending-types
resources:
  - title: "TypeScript Handbook: Interfaces vs Intersections"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#interfaces-vs-intersections
    kind: docs
    note: "The handbook's note on the difference this lesson shows, how the two handle conflicting members. Read it alongside the console sessions here."
  - title: "TypeScript Handbook: The never Type"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#the-never-type
    kind: reference
    note: "`never` is the empty type, and no value is assignable to it. An intersection collapses a conflicting property to `never`, which is why assigning anything to that property then fails."
---

## Two ways to combine shapes

You have met both tools already. An interface combines shapes with `extends`, as the interfaces lesson showed, and an alias combines them with the `&` intersection operator from [[unions-and-literals]]. When the pieces fit, the result is the same, an object with every member of both:

```console runnable
$ mkdir -p ~/lab/type-aliases-vs-interfaces/combining

$ cd ~/lab/type-aliases-vs-interfaces/combining

$ cat > both.ts <<'EOF'
interface Named { name: string }

// extends: an interface built on Named
interface PersonI extends Named {
  age: number
}

// intersection: an alias combining the same pieces
type PersonT = Named & { age: number }

const a: PersonI = { name: "Ada", age: 40 }
const b: PersonT = { name: "Grace", age: 50 }
console.log(a.name + " " + a.age, b.name + " " + b.age)
EOF

$ node both.ts
Ada 40 Grace 50
```

`PersonI`, built with `extends`, and `PersonT`, built with `&`, describe the same object, a `name` plus an `age`. When the members agree, the two are interchangeable, and the choice between them is a matter of style that the next lesson settles. The difference shows only when the members disagree.

## A conflict in extends fails at the declaration

Extend an interface but give a property a type that conflicts with the base, and the compiler stops you there. The derived interface itself is invalid:

```console runnable
$ cat > ext-conflict.ts <<'EOF'
interface Base {
  id: string
}

interface Sub extends Base {
  id: number
}
EOF

$ tsc --noEmit ext-conflict.ts
ext-conflict.ts(5,11): error TS2430: Interface 'Sub' incorrectly extends interface 'Base'.
  Types of property 'id' are incompatible.
    Type 'number' is not assignable to type 'string'.
```

`Base` says `id` is a `string`, and `Sub` tries to change it to a `number`. A derived interface may narrow a property to a subtype, such as the literal type `"a"`, but `number` is not a kind of `string`. So `TS2430` fires on line 5, the `extends` clause itself. You learn the shape is contradictory when you declare it, before any object exists, and the error sits next to the mistake.

## The same conflict in an intersection becomes never

Write the conflict as an intersection and the compiler says nothing at the declaration. It combines `id: string` and `id: number` by intersecting them, and the only type that is both a string and a number is `never`, the empty type. No value can satisfy that, but you do not find out until you try:

```console runnable
$ cat > int-conflict.ts <<'EOF'
type A = { id: string }
type B = { id: number }
type C = A & B

const c: C = { id: "x" }
EOF

$ tsc --noEmit int-conflict.ts
int-conflict.ts(5,16): error TS2322: Type 'string' is not assignable to type 'never'.
```

The error is `TS2322` on line 5, the assignment, and not on line 3 where `C` is defined. The type `C` was accepted, and its `id` became `never`. The failure waited until you gave `id` a value, and then it spoke in terms of `never` instead of naming the original conflict. A declaration file shows the `never` directly. Write a function that reads `id` from a `C`, and let the compiler infer its return type:

```console runnable
$ cat > never-probe.ts <<'EOF'
type A = { id: string }
type B = { id: number }
type C = A & B

function idOf(c: C) {
  return c.id
}
EOF

$ tsc --declaration --emitDeclarationOnly never-probe.ts

$ cat never-probe.d.ts
type A = {
    id: string;
};
type B = {
    id: number;
};
type C = A & B;
declare function idOf(c: C): never;
```

The compiler inferred `never` as the return type of `idOf`, because `never` is the type of `id` on the intersection. That is why every attempt to supply a value for `id` fails. The intersection did not refuse the conflict. It folded it into a property that nothing can fill.

```quiz
id: evi-where-error
question: "An interface `extends` a base and declares a property with a conflicting type. Where does the error appear?"
options:
  - text: "On the `extends` clause, because `extends` checks the conflict when the interface is declared and reports `TS2430`"
    correct: true
  - "On the first object that uses the interface, because the check waits until there is a value"
  - "Nowhere, because the property becomes `never` with no error"
  - "Only at runtime, because property types are compared when the code runs"
explain: "`extends` checks compatibility when the interface is declared, so a conflicting property is `TS2430` right there. It is the intersection that defers the problem by making the property `never`."
```

```quiz
id: evi-intersection-conflict
question: "`type C = { id: string } & { id: number }`. What is the type of `C[\"id\"]`?"
options:
  - text: "`never`, because no value is both a `string` and a `number`"
    correct: true
  - "`string | number`, because the intersection keeps either type"
  - "`string`, because the first member wins"
  - "No type at all, because the declaration fails with `TS2430`"
explain: "An intersection combines the two `id` types by intersecting them, and `string & number` is `never`. The declaration is accepted, and any value for `id` then fails, because nothing is assignable to `never`."
```

## Why this favours extends for object shapes

The difference is when you learn of a mistake. `extends` reports a contradictory shape at the declaration and names the property that conflicts, close to the cause, where it is easy to fix. An intersection accepts the contradiction, hides it in a `never` and later reports a confusing "not assignable to `never`" error wherever the type is used. For building object shapes you want the early, local error, which is one reason the next lesson prefers interfaces for object shapes. Intersections remain the right tool for combining types that are not plain object shapes, and for combinations where no conflict can arise.

```mistakes
- **Reading a "not assignable to `never`" error as a bug in your value.** The value is fine. An intersection upstream collapsed a property to `never` by combining incompatible types, so trace the property back to the `&` that created it.
- **Expecting an intersection to reject a conflict like `extends` does.** It intersects the conflicting members into `never` and stays silent until something tries to fill them.
- **Thinking `extends` and `&` are always equivalent.** They match only when the members agree. On a conflict, `extends` fails at the declaration with `TS2430`, while `&` produces a `never` and a later `TS2322`.
- **Combining object shapes with an intersection only to avoid interfaces.** You can, but you trade early, local errors for late, cryptic ones. Prefer `extends` for object shapes.
```

## Practice

```task
id: evi-compare-combine
title: Combine the same shapes two ways
goal: |
  Work in `~/lab/type-aliases-vs-interfaces/combining`. Write `combine.ts` that defines `interface Pos { x: number }`, then builds `interface Point3 extends Pos { z: number }` and a parallel alias `type Point3T = Pos & { z: number }`. Declare one value of each, `p: Point3` and `q: Point3T`, with real numbers, and print `p.x + p.z + q.x + q.z`.

  Both combinations agree, so it must type-check and print:

  ```
  10
  ```

  Use values that sum to 10, such as `x: 1, z: 4` for each.
setup: |
  mkdir -p /home/learner/lab/type-aliases-vs-interfaces/combining
hints:
  - '`interface Point3 extends Pos { z: number }` and `type Point3T = Pos & { z: number }`.'
  - 'Pick numbers whose four-way sum is 10.'
  - 'Print with `console.log(p.x + p.z + q.x + q.z)`.'
checks:
  - name: Both combinations work and the sum prints
    run: cd /home/learner/lab/type-aliases-vs-interfaces/combining && node combine.ts
    expect: "10"
  - name: It type-checks cleanly
    run: cd /home/learner/lab/type-aliases-vs-interfaces/combining && tsc --noEmit combine.ts && echo clean
    expect: clean
solution: |
  cd ~/lab/type-aliases-vs-interfaces/combining
  cat > combine.ts <<'EOF'
  interface Pos {
    x: number
  }

  interface Point3 extends Pos {
    z: number
  }

  type Point3T = Pos & { z: number }

  const p: Point3 = { x: 1, z: 4 }
  const q: Point3T = { x: 1, z: 4 }
  console.log(p.x + p.z + q.x + q.z)
  EOF
  node combine.ts
```

```task
id: evi-two-conflicts
title: Trigger both conflict errors
goal: |
  Still in `~/lab/type-aliases-vs-interfaces/combining`, write two files.

  In `ext.ts`, write `interface Base { id: string }` and `interface Sub extends Base { id: number }`, a conflicting `extends`. Confirm that `tsc --noEmit ext.ts` reports `TS2430`.

  In `int.ts`, write `type A = { id: string }`, `type B = { id: number }`, `type C = A & B` and `const c: C = { id: "x" }`, the same conflict as an intersection. Confirm that `tsc --noEmit int.ts` reports `TS2322`, the failed assignment to `never`.
setup: |
  mkdir -p /home/learner/lab/type-aliases-vs-interfaces/combining
hints:
  - 'The `extends` conflict fails at the declaration with `TS2430`.'
  - 'The intersection conflict fails at the assignment with `TS2322`, saying the value is not assignable to `never`.'
  - 'Grep each one, as in `tsc --noEmit ext.ts 2>&1 | grep -q TS2430`.'
checks:
  - name: The conflicting extends is TS2430
    run: cd /home/learner/lab/type-aliases-vs-interfaces/combining && tsc --noEmit ext.ts 2>&1 | grep -q "TS2430" && echo ext-caught
    expect: ext-caught
  - name: The conflicting intersection is TS2322 on assignment
    run: cd /home/learner/lab/type-aliases-vs-interfaces/combining && tsc --noEmit int.ts 2>&1 | grep -q "TS2322" && echo int-caught
    expect: int-caught
solution: |
  cd ~/lab/type-aliases-vs-interfaces/combining
  cat > ext.ts <<'EOF'
  interface Base {
    id: string
  }

  interface Sub extends Base {
    id: number
  }
  EOF
  tsc --noEmit ext.ts

  cat > int.ts <<'EOF'
  type A = { id: string }
  type B = { id: number }
  type C = A & B

  const c: C = { id: "x" }
  EOF
  tsc --noEmit int.ts
```
