---
id: extends-vs-intersection
title: extends versus intersection
summary: "Combining shapes has two spellings: an interface's `extends` clause and an alias's `&` intersection. When the shapes agree they produce the same combined type, but they part ways on conflict. `extends` with an incompatible property is rejected at the declaration with `TS2430` — the compiler tells you the interface is wrong where you wrote it. An intersection with the same conflict is accepted silently; it makes the property `never`, and the error surfaces only later, when you try to give it a value. This lesson builds both, compares the combined result, and triggers each conflict error so you can read where and when it fires."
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
    note: "The official note on the exact difference this lesson demonstrates — how the two handle conflicting members differently. Read it alongside the console sessions here."
  - title: "TypeScript Handbook: The never Type"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#the-never-type
    kind: reference
    note: "`never` is the empty type — no value is assignable to it. It is what an intersection collapses a conflicting property to, which is why assigning anything then fails."
---

## Two ways to combine shapes

You have met both tools already. An interface combines shapes with `extends`, from the interfaces lesson; an alias combines them with the `&` intersection operator. When the pieces fit, the result is the same — an object with every member of both:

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

`PersonI` via `extends` and `PersonT` via `&` describe the same object — `name` plus `age`. For the agreeing case they are interchangeable, and the choice is the style call the next lesson, on when to use which, settles. The difference shows only when the members **disagree**.

## A conflict in extends: rejected at the declaration

Extend an interface but give a property a type the base already gave differently, and the compiler stops you right there — the derived interface is itself invalid:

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

`Base` says `id` is a `string`; `Sub` tries to narrow it to `number`. That is not a legal refinement, so `TS2430` fires on **line 5 — the `extends` clause itself**. You learn the shape is contradictory at the moment you declare it, before any object exists. The error is local to the mistake.

## The same conflict in an intersection: becomes never

Write the conflict as an intersection and the compiler says nothing at the declaration. It combines `id: string` and `id: number` by intersecting them — and the only type that is both a string and a number is `never`, the empty type. No value can satisfy that, but you do not find out until you try:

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

The error is `TS2322` on **line 5 — the assignment**, not on line 3 where `C` is defined. The type `C` was accepted; its `id` quietly became `never`. The failure waited until you gave `id` a value, and when it came it spoke in terms of `never` rather than naming the original conflict. You can confirm `id` really is `never` by reading it in a declaration file:

```console runnable
$ cat > never-probe.ts <<'EOF'
type A = { id: string }
type B = { id: number }
type C = A & B
type IdOfC = C["id"]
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
type IdOfC = C["id"];
```

`IdOfC` is `C["id"]` — the type of `id` on the intersection. It resolves to `never`, which is why every attempt to supply a value for it fails. The intersection did not refuse the conflict; it folded it into a property nothing can fill.

```quiz
id: evi-where-error
question: "An interface `extends` a base and declares a property with a conflicting type. Where does the error appear?"
options:
  - text: "On the `extends` clause — `TS2430`, at the declaration itself"
    correct: true
  - "On the first object that uses the interface"
  - "Nowhere; the property becomes `never`"
  - "At runtime only"
explain: "`extends` checks compatibility when the interface is declared, so a conflicting property is `TS2430` right there. The intersection path is the one that defers the problem to the property becoming `never`."
```

```quiz
id: evi-intersection-conflict
question: "`type C = { id: string } & { id: number }`. What is the type of `C[\"id\"]`?"
options:
  - text: "`never` — the only type that is both `string` and `number`"
    correct: true
  - "`string | number`"
  - "`string` — the first one wins"
  - "A `TS2430` error at the declaration"
explain: "An intersection combines the two `id` types by intersecting them, and `string & number` is `never`. The declaration is accepted; any value for `id` then fails because nothing is assignable to `never`."
```

## Why this favours extends for object shapes

The practical lesson is about *when* you learn of a mistake. `extends` reports a contradictory shape at the declaration, in terms of the property that conflicts — close to the cause, easy to fix. An intersection accepts the contradiction, buries it in a `never`, and surfaces a confusing "not assignable to `never`" error at some distant use site. For building object shapes you want the early, local error, which is one of the reasons the next lesson leans on interfaces for object shapes. Intersections remain the right tool for combining types that are *not* plain object shapes, and for genuinely compatible combinations where no conflict can arise.

```mistakes
- **Reading a "not assignable to `never`" error as a bug in your value.** The value is fine; an intersection upstream collapsed a property to `never` by combining incompatible types. Trace the property back to the `&` that created it.
- **Expecting an intersection to reject a conflict like `extends` does.** It will not — it intersects the conflicting members into `never` and stays silent until something tries to fill them.
- **Thinking `extends` and `&` are always equivalent.** They match only when the members agree. On a conflict, `extends` errors at the declaration (`TS2430`); `&` defers to a `never` and a later `TS2322`.
- **Using an intersection to combine object shapes just to avoid interfaces.** You can, but you trade early, local errors for late, cryptic ones. Prefer `extends` for object shapes.
```

## Practice

```task
id: evi-compare-combine
title: Combine the same shapes two ways
goal: |
  Work in `~/lab/type-aliases-vs-interfaces/combining`. Write `combine.ts` that defines `interface Pos { x: number }`, then builds `interface Point3 extends Pos { z: number }` and a parallel alias `type Point3T = Pos & { z: number }`. Declare one value of each (`p: Point3` and `q: Point3T`) with real numbers, and print `p.x + p.z + q.x + q.z`.

  Both combinations agree, so it must type-check and print:

  ```
  10
  ```

  (Use values that sum to 10, e.g. `x: 1, z: 4` for each.)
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

  In `ext.ts`: `interface Base { id: string }` and `interface Sub extends Base { id: number }` — a conflicting `extends`. Confirm `tsc --noEmit ext.ts` reports `TS2430`.

  In `int.ts`: `type A = { id: string }`, `type B = { id: number }`, `type C = A & B`, and `const c: C = { id: "x" }` — the same conflict as an intersection. Confirm `tsc --noEmit int.ts` reports `TS2322` (the `never` assignment failure).
setup: |
  mkdir -p /home/learner/lab/type-aliases-vs-interfaces/combining
hints:
  - 'The `extends` conflict errors at the declaration: `TS2430`.'
  - 'The intersection conflict errors at the assignment: `TS2322`, "not assignable to never".'
  - 'Grep each: `tsc --noEmit ext.ts 2>&1 | grep -q TS2430`.'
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
