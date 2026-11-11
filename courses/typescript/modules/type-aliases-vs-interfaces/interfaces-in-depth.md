---
id: interfaces-in-depth
title: Interfaces in depth
summary: "An interface names the shape of an object, and it comes with two moves an object-shaped alias shares but an interface is built around: `extends`, which builds a new interface on top of one or more existing ones, and `implements`, which makes a class promise to provide an interface's members. This lesson declares and extends interfaces, chains and combines several with a single `extends`, and puts an interface on a class with `implements` — watching the compiler reject a class that leaves a required member out with `TS2420`."
minutes: 24
objectives:
  - "Declare an interface for an object shape"
  - "Build one interface on another with `extends`, including extending several at once"
  - "Make a class satisfy an interface with `implements`"
  - "Read the `TS2420` error a class gets when it omits a required member"
  - "Know that `implements` is a compile-time check that adds no runtime code"
sources:
  - title: "TypeScript Handbook: Interfaces"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
  - title: "TypeScript Handbook: Extending Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#extending-types
  - title: "TypeScript Handbook: class implements"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#implements-clauses
resources:
  - title: "TypeScript Handbook: Classes"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html
    kind: docs
    note: "The full classes chapter. This lesson uses only `implements`; the module [[classes]] covers fields, modifiers, inheritance and the rest."
  - title: "TypeScript Handbook: Objects"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#property-modifiers
    kind: reference
    note: "Optional (`?`), readonly, and index-signature members on an interface. The object-shape toolkit this lesson builds interfaces from."
---

## Declaring an interface

An interface names an object shape with the `interface` keyword and a block of members. Unlike an alias, there is no `=` — the body *is* the definition:

```console runnable
$ mkdir -p ~/lab/type-aliases-vs-interfaces/interfaces

$ cd ~/lab/type-aliases-vs-interfaces/interfaces

$ cat > named.ts <<'EOF'
interface Named {
  name: string
}

const n: Named = { name: "Ada" }
console.log(n.name)
EOF

$ node named.ts
Ada
```

`Named` describes any object with a `name` string. That is all an interface ever describes — an object shape. It cannot be a union, a tuple, or a bare primitive; those are the alias's job, from the previous lesson. What the interface adds is a pair of moves designed around building shapes up and attaching them to classes.

## Building on an interface with extends

`extends` makes a new interface that has everything the base interface has, plus more. The derived interface is assignable wherever the base is expected:

```console runnable
$ cat > extends.ts <<'EOF'
interface Named {
  name: string
}

interface Aged extends Named {
  age: number
}

const person: Aged = { name: "Ada", age: 40 }
console.log(person.name + " is " + person.age)
EOF

$ node extends.ts
Ada is 40
```

`Aged` extends `Named`, so an `Aged` object must supply `name` *and* `age`. One interface can extend several at once — list them comma-separated, and the new interface collects every member:

```console runnable
$ cat > multi.ts <<'EOF'
interface Named {
  name: string
}

interface Timed {
  at: number
}

interface UiEvent extends Named, Timed {
  kind: string
}

const e: UiEvent = { name: "click", at: 5, kind: "ui" }
console.log(e.name, e.at, e.kind)
EOF

$ node multi.ts
click 5 ui
```

`UiEvent` extends both `Named` and `Timed` and adds `kind`, so it requires all three members. Extending several interfaces is the clean way to compose small, focused shapes into a larger one.

```quiz
id: id-extends
question: "An interface `Aged extends Named` where `Named` has `name: string` and `Aged` adds `age: number`. What must an `Aged` object have?"
options:
  - text: "Both `name` and `age` — `extends` inherits every member of the base"
    correct: true
  - "Only `age` — the new member replaces the base"
  - "Only `name` — the base wins"
  - "Either one, but not both"
explain: "`extends` builds the derived interface on top of the base, so it requires the base's members plus its own. An `Aged` needs both `name` and `age`."
```

## Putting an interface on a class with implements

An `implements` clause makes a class promise to provide everything an interface declares. The compiler checks the promise and reports any gap:

```console runnable
$ cat > implements.ts <<'EOF'
interface Named {
  name: string
}

interface Aged extends Named {
  age: number
}

class Person implements Aged {
  name = "Ada"
}
EOF

$ tsc --noEmit implements.ts
implements.ts(8,7): error TS2420: Class 'Person' incorrectly implements interface 'Aged'.
  Property 'age' is missing in type 'Person' but required in type 'Aged'.
```

`Person` claims to implement `Aged`, which requires both `name` and `age`, but the class only has `name`. The compiler reports `TS2420` and names exactly what is missing: `age`. Add the field and the error clears:

```console runnable
$ cat > implements2.ts <<'EOF'
interface Named {
  name: string
}

interface Aged extends Named {
  age: number
}

class Person implements Aged {
  name = "Ada"
  age = 40
}

const p = new Person()
console.log(p.name, p.age)
EOF

$ node implements2.ts
Ada 40
```

Now `Person` supplies both members, so it satisfies `Aged`. A class can implement several interfaces at once — `class X implements A, B` — the same way one interface can extend several.

## implements is a check, not inheritance

A crucial point: `implements` adds **no runtime code**. It does not copy any members into the class, give it default values, or create a base to call. It is purely a compile-time assertion that the class's own members cover the interface. Emit the JavaScript and the clause is gone entirely:

```console runnable
$ cat > erase.ts <<'EOF'
interface Named {
  name: string
}

class Person implements Named {
  name = "Ada"
}
EOF

$ tsc --target es2022 erase.ts

$ cat erase.js
"use strict";
class Person {
    name = "Ada";
}
```

The emitted class has no trace of `Named` or `implements` — the interface existed only to be checked. This is the difference between `implements` (a promise the class keeps itself) and `extends` on a class (real inheritance from a base class, covered in [[classes]]). An interface brings a contract, never an implementation.

```mistakes
- **Expecting `implements` to supply members.** It never fills anything in. If the class does not declare every member the interface requires, you get `TS2420`. Implement them yourself.
- **Reading `TS2420` as a class bug alone.** The message names the exact missing property — add that member (or fix its type) rather than guessing.
- **Confusing `implements` with `extends` on a class.** `implements Iface` is a compile-time contract with no runtime effect; `extends BaseClass` is real inheritance. A class can do both.
- **Trying to `extends` a union into an interface.** `interface X extends SomeUnion` fails — an interface can only extend object-shaped types (interfaces or object-shape aliases), never a union.
```

## Practice

```task
id: id-extend-and-implement
title: Compose two interfaces and implement them
goal: |
  Work in `~/lab/type-aliases-vs-interfaces/interfaces`. Write `account.ts` with an interface `Identified` (a `id: string`), an interface `Balanced` (a `balance: number`), and an interface `Account` that extends both and adds `owner: string`.

  Then write a `class BankAccount implements Account` that provides all three members (`id`, `balance`, `owner`) as fields, construct one, and print `owner + ":" + balance`. It must type-check and print:

  ```
  Ada:100
  ```
setup: |
  mkdir -p /home/learner/lab/type-aliases-vs-interfaces/interfaces
hints:
  - 'Extend both bases at once: `interface Account extends Identified, Balanced { owner: string }`.'
  - 'The class must declare `id`, `balance`, and `owner` or it fails `TS2420`.'
  - 'Print with `console.log(a.owner + ":" + a.balance)`.'
checks:
  - name: The class implements the composed interface and runs
    run: cd /home/learner/lab/type-aliases-vs-interfaces/interfaces && node account.ts
    expect: "Ada:100"
  - name: It type-checks cleanly
    run: cd /home/learner/lab/type-aliases-vs-interfaces/interfaces && tsc --noEmit account.ts && echo clean
    expect: clean
solution: |
  cd ~/lab/type-aliases-vs-interfaces/interfaces
  cat > account.ts <<'EOF'
  interface Identified {
    id: string
  }

  interface Balanced {
    balance: number
  }

  interface Account extends Identified, Balanced {
    owner: string
  }

  class BankAccount implements Account {
    id = "A1"
    balance = 100
    owner = "Ada"
  }

  const a = new BankAccount()
  console.log(a.owner + ":" + a.balance)
  EOF
  node account.ts
```

```task
id: id-catch-ts2420
title: Catch the missing-member error
goal: |
  Still in `~/lab/type-aliases-vs-interfaces/interfaces`, write `gap.ts` with an interface `Shape` requiring `area: number` and `name: string`, and a `class Circle implements Shape` that declares only `area` (leave `name` out).

  Run `tsc --noEmit gap.ts` and confirm the compiler reports `TS2420` — the class incorrectly implements the interface because `name` is missing.
setup: |
  mkdir -p /home/learner/lab/type-aliases-vs-interfaces/interfaces
hints:
  - 'The interface needs two members; the class should declare only one.'
  - 'The error is `TS2420`, naming `name` as the missing property.'
  - 'Grep for it: `tsc --noEmit gap.ts 2>&1 | grep -q TS2420`.'
checks:
  - name: The incomplete class is rejected with TS2420
    run: cd /home/learner/lab/type-aliases-vs-interfaces/interfaces && tsc --noEmit gap.ts 2>&1 | grep -q "TS2420" && echo caught
    expect: caught
solution: |
  cd ~/lab/type-aliases-vs-interfaces/interfaces
  cat > gap.ts <<'EOF'
  interface Shape {
    area: number
    name: string
  }

  class Circle implements Shape {
    area = 3.14
  }
  EOF
  tsc --noEmit gap.ts
```
