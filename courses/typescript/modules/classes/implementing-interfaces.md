---
id: implementing-interfaces
title: "Implementing interfaces"
summary: "An `implements` clause asks the compiler to check that a class provides everything an interface requires — it is a promise verified at compile time, not a copy of any code. A class can implement several interfaces at once, and each missing or wrong member is its own error: `TS2420` for a member the class forgot, `TS2416` for one whose type does not match. Because `implements` adds no members and emits no runtime code, the class must still declare every field and method itself; the compiled JavaScript shows the interface vanish completely. This lesson implements one interface and several, reads both errors, and proves the no-runtime-code rule from the emitted output."
minutes: 22
objectives:
  - "Make a class satisfy an interface with `implements`"
  - "Implement several interfaces with one class"
  - "Read the `TS2420` error for a missing member"
  - "Read the `TS2416` error for a member of the wrong type"
  - "Explain that `implements` is a check that adds no members and no runtime code"
sources:
  - title: "TypeScript Handbook: implements Clauses"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#implements-clauses
  - title: "TypeScript Handbook: Cautions (implements)"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#cautions
  - title: "MDN: Classes"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes
---

## implements is a promise, not inheritance

An interface describes a shape — a set of members and their types (the subject of [[type-aliases-vs-interfaces]]). When you write `class C implements I`, you ask the compiler to **check** that `C` has everything `I` requires. That is all `implements` does: it verifies. It does not hand the class any members, and it does not generate any code. Contrast that with the `extends` of the inheritance lesson, which really does inherit the base's implementation.

```console runnable
$ mkdir -p ~/lab/classes/implementing-interfaces

$ cd ~/lab/classes/implementing-interfaces

$ cat > person.ts <<'EOF'
interface Named {
  name: string
  greet(): string
}
class Person implements Named {
  constructor(public name: string) {}
  greet() {
    return "Hi, " + this.name
  }
}
console.log(new Person("Ada").greet())
EOF

$ tsx person.ts
Hi, Ada
```

`Person implements Named` promised two things: a `name` field of type `string` and a `greet()` method returning `string`. The class supplies both — `name` via a parameter property, `greet` as a method — so the check passes and the program prints `Hi, Ada`. The important word is *supplies*: the class had to declare `name` and `greet` itself. `implements` did not add them; it only confirmed they were there.

## Several interfaces at once

A class can implement any number of interfaces, separated by commas. It then has to satisfy all of them — a natural way to say "this class plays several roles":

```console runnable
$ cat > roles.ts <<'EOF'
interface Named {
  name: string
}
interface Greeter {
  greet(): string
}
class Person implements Named, Greeter {
  constructor(public name: string) {}
  greet() {
    return "Hi, " + this.name
  }
}
const p = new Person("Ada")
console.log(p.name)
console.log(p.greet())
EOF

$ tsx roles.ts
Ada
Hi, Ada
```

`Person implements Named, Greeter` must have a `name` *and* a `greet`, which it does. Splitting the requirements into two small interfaces lets other classes pick up just one role — a `Robot` could be a `Greeter` without being `Named`. The class satisfies each interface independently.

```quiz
id: ii-implements-adds-nothing
question: "A class is declared `class Person implements Named`, where `Named` requires a `name: string`. Does `implements` give the class a `name` field?"
options:
  - text: "No — `implements` only checks that the class has `name`; the class must declare it itself"
    correct: true
  - "Yes — `implements` copies the members from the interface"
  - "Yes, but only the types, not the values"
  - "Only if the interface members are marked `public`"
explain: "`implements` is a compile-time check, not inheritance. It verifies the class satisfies the interface but adds no members. The class declares every field and method; forgetting one is an error."
```

## The two checks: missing and wrong

Because `implements` verifies, it has two ways to fail. Forget a required member, and the class does not satisfy the interface:

```console runnable
$ cat > missing.ts <<'EOF'
interface Named {
  name: string
  greet(): string
}
class Bad implements Named {
  name = "x"
}
EOF

$ tsc --noEmit missing.ts
missing.ts(5,7): error TS2420: Class 'Bad' incorrectly implements interface 'Named'.
  Property 'greet' is missing in type 'Bad' but required in type 'Named'.
```

`TS2420` names the class, the interface, and the exact missing member — `greet`. The error sits on the class declaration, because the whole class fails to live up to its promise. Supply a member but give it the wrong type, and you get a different, more specific error:

```console runnable
$ cat > wrong.ts <<'EOF'
interface Named {
  name: string
  greet(): string
}
class Wrong implements Named {
  name = "x"
  greet() {
    return 42
  }
}
EOF

$ tsc --noEmit wrong.ts
wrong.ts(7,3): error TS2416: Property 'greet' in type 'Wrong' is not assignable to the same property in base type 'Named'.
  Type '() => number' is not assignable to type '() => string'.
    Type 'number' is not assignable to type 'string'.
```

`TS2416` points at the member itself — `greet` here returns `number`, but `Named` requires `string`. The nested lines walk you down to the root: `() => number` is not `() => string` because `number` is not `string`. Between `TS2420` for a missing member and `TS2416` for a mismatched one, the compiler guarantees a class that claims an interface really honors it.

## implements emits no runtime code

The clearest proof that `implements` is a pure compile-time check is the emitted JavaScript: the interface and the clause vanish entirely. Compile the first example and read the output:

```console runnable
$ tsc --target es2022 person.ts

$ cat person.js
"use strict";
class Person {
    name;
    constructor(name) {
        this.name = name;
    }
    greet() {
        return "Hi, " + this.name;
    }
}
console.log(new Person("Ada").greet());
```

There is no `Named` anywhere — no `interface` declaration (interfaces are types, always erased) and no `implements` clause on the class. The compiled `Person` is exactly what you would write without the interface at all. The interface did its whole job at compile time, checking the class, and then disappeared. This is why `implements` costs nothing at runtime and why it adds nothing: it is a contract the compiler checks and then throws away.

```quiz
id: ii-no-runtime
question: "After `class Person implements Named` is compiled to JavaScript, what remains of `Named` and the `implements` clause?"
options:
  - text: "Nothing — the interface and the clause are erased; the class is identical to one with no `implements`"
    correct: true
  - "A hidden `Named` object the class references at runtime"
  - "A runtime check that throws if the class is missing a member"
  - "A copy of the interface's members added to the class"
explain: "An interface is a type, and `implements` is a compile-time check. Both are erased on compile, so the emitted class carries no trace of them and the check adds zero runtime cost."
```

```mistakes
- **Expecting `implements` to supply members.** It only checks. A class must declare every field and method the interface requires; `implements Named` does not give you `name`.
- **Confusing `implements` with `extends`.** `extends` inherits a base class's implementation; `implements` inherits nothing and merely verifies a shape. A class can `extends` one class but `implements` many interfaces.
- **Reading `TS2420` as a member-level error.** It sits on the class because the class as a whole fails the interface. The member-level mismatch is the separate `TS2416`.
- **Assuming the interface exists at runtime.** It does not — interfaces are erased. You cannot check `x instanceof Named`; use a type guard from [[type-guards-and-assertions]] instead.
```

## Practice

```task
id: ii-repository
title: Implement a two-method interface
goal: |
  Work in `~/lab/classes/implementing-interfaces`. Write `store.ts` with an interface `Store` requiring `set(key: string, value: number): void` and `get(key: string): number | undefined`. Write a class `MemoryStore implements Store` backed by a `Map<string, number>`. Set `"a"` to `1`, print `get("a")`, then print `get("missing")`.

  Run it with `tsx`. The output must be exactly:

  ```
  1
  undefined
  ```
setup: |
  mkdir -p /home/learner/lab/classes/implementing-interfaces
hints:
  - 'Back the class with a `#data = new Map<string, number>()` field.'
  - 'The class must declare both `set` and `get` itself — `implements` adds nothing.'
  - '`Map.get` already returns `number | undefined`, which matches the interface.'
checks:
  - name: The class implements the interface
    run: cd /home/learner/lab/classes/implementing-interfaces && grep -qE 'implements Store' store.ts && echo ok
    expect: ok
  - name: Get returns the value then undefined
    run: cd /home/learner/lab/classes/implementing-interfaces && tsx store.ts
    expect: |
      1
      undefined
solution: |
  cd ~/lab/classes/implementing-interfaces
  cat > store.ts <<'EOF'
  interface Store {
    set(key: string, value: number): void
    get(key: string): number | undefined
  }
  class MemoryStore implements Store {
    #data = new Map<string, number>()
    set(key: string, value: number): void {
      this.#data.set(key, value)
    }
    get(key: string): number | undefined {
      return this.#data.get(key)
    }
  }
  const s = new MemoryStore()
  s.set("a", 1)
  console.log(s.get("a"))
  console.log(s.get("missing"))
  EOF
  tsx store.ts
```

```task
id: ii-missing-member
title: Prove a missing member is caught
goal: |
  Still in `~/lab/classes/implementing-interfaces`, write `incomplete.ts` with an interface `Logger` requiring `info(msg: string): void` and `warn(msg: string): void`, and a class `ConsoleLogger implements Logger` that defines only `info` — leaving out `warn`.

  Confirm the compiler rejects the class: `tsc --noEmit incomplete.ts` must report a `TS2420` error.
setup: |
  mkdir -p /home/learner/lab/classes/implementing-interfaces
hints:
  - 'The interface needs two methods; the class defines only one.'
  - 'The error lands on the class declaration, naming the missing `warn`.'
  - 'Grep the compiler output for `TS2420`.'
checks:
  - name: The missing member is a TS2420 error
    run: cd /home/learner/lab/classes/implementing-interfaces && tsc --noEmit incomplete.ts 2>&1 | grep -q 'TS2420' && echo caught
    expect: caught
solution: |
  cd ~/lab/classes/implementing-interfaces
  cat > incomplete.ts <<'EOF'
  interface Logger {
    info(msg: string): void
    warn(msg: string): void
  }
  class ConsoleLogger implements Logger {
    info(msg: string): void {
      console.log("info: " + msg)
    }
  }
  EOF
  tsc --noEmit incomplete.ts 2>&1 | grep 'TS2420'
```
