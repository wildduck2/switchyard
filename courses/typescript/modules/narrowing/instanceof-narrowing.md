---
id: instanceof-narrowing
title: instanceof narrowing
summary: "When a union is made of class instances, `instanceof` is the guard that fits: `a instanceof Dog` is true when `a` was built from `Dog` (or a subclass), and TypeScript narrows the union to `Dog` on the true side and to the rest on the false side. It works for your own classes and for the built-in constructors — `Date`, `Array`, `Error`, `RegExp`, `Map` — because the test is really about the prototype chain. This lesson narrows a union of two classes, uses `instanceof Date` on a built-in, and explains what the operator checks at runtime and where it falls short."
minutes: 22
objectives:
  - "Narrow a union of class instances with `instanceof`"
  - "Use `instanceof` with a built-in constructor like `Date`"
  - "Explain that `instanceof` tests the prototype chain, so subclasses match too"
  - "Know that `instanceof` needs a real constructor, not a plain object type alias"
  - "Choose `instanceof` for classes and `in` or a tag for plain object shapes"
sources:
  - title: "TypeScript Handbook: instanceof narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#instanceof-narrowing
  - title: "MDN: instanceof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/instanceof
  - title: "MDN: Date.prototype.toISOString"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Date/toISOString
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The chapter the `instanceof` guard belongs to, alongside `typeof`, `in` and discriminated unions. The map of which guard suits which union."
  - title: "MDN: Object prototypes"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Inheritance_and_the_prototype_chain
    kind: reference
    note: "The prototype chain `instanceof` walks. Explains why a subclass instance is `instanceof` its parent, and why `instanceof` cannot see across realms (iframes, workers)."
---

## instanceof narrows a union of classes

Classes (the subject of [[classes]]) create values you can test with `instanceof`. Given a union of two classes, calling a method that lives on only one of them is an error on the union — the same rule as every other narrowing lesson:

```console runnable
$ mkdir -p ~/lab/narrowing/instanceof

$ cd ~/lab/narrowing/instanceof

$ cat > speak-broken.ts <<'EOF'
class Dog {
  bark(): string { return "woof" }
}
class Cat {
  meow(): string { return "meow" }
}
function speak(a: Dog | Cat): string {
  return a.bark()
}
EOF

$ tsc --noEmit speak-broken.ts
speak-broken.ts(8,12): error TS2339: Property 'bark' does not exist on type 'Cat | Dog'.
  Property 'bark' does not exist on type 'Cat'.
```

`bark` is a `Dog` method; a `Cat` has none, so the union rejects it. An `instanceof Dog` test narrows the union: inside the `if`, `a` is a `Dog`; past it, the only member left is `Cat`:

```console runnable
$ cat > speak.ts <<'EOF'
class Dog {
  bark(): string { return "woof" }
}
class Cat {
  meow(): string { return "meow" }
}
function speak(a: Dog | Cat): string {
  if (a instanceof Dog) {
    return a.bark()
  }
  return a.meow()
}
console.log(speak(new Dog()))
console.log(speak(new Cat()))
EOF

$ tsc --noEmit speak.ts

$ node speak.ts
woof
meow
```

`new Dog()` took the `instanceof Dog` branch and barked; `new Cat()` fell through and meowed. The guard reads exactly like the English: "if `a` is a Dog." The right-hand side is the class itself (`Dog`), not a string.

## instanceof works on built-ins

The operator is not limited to your classes. Every value made with a constructor — `Date`, `Array`, `Error`, `RegExp`, `Map` — answers `instanceof`. A common use is a parameter that is "already a `Date` or the raw text for one":

```console runnable
$ cat > astext.ts <<'EOF'
function asText(x: Date | string): string {
  if (x instanceof Date) {
    return x.toISOString()
  }
  return x
}
console.log(asText(new Date("2020-01-02T03:04:05.000Z")))
console.log(asText("already text"))
EOF

$ node astext.ts
2020-01-02T03:04:05.000Z
already text
```

Inside `if (x instanceof Date)`, `x` is a `Date`, so `x.toISOString()` is available; otherwise `x` is the `string` and is returned as-is. `toISOString()` renders the date in the fixed `YYYY-MM-DDTHH:mm:ss.sssZ` UTC form, which is why the first line comes back exactly as the input string — it was parsed to that instant and printed back.

## What instanceof really tests

`a instanceof Dog` is true when `Dog.prototype` sits somewhere on `a`'s prototype chain. Two consequences follow from that:

- **Subclasses match.** If `class Puppy extends Dog {}`, then `new Puppy() instanceof Dog` is `true` — the chain runs through `Dog`. So `instanceof` narrows to the parent type, which is usually what you want.
- **You need a real constructor.** `instanceof` only works against something with a `.prototype` — a class or a constructor function. You cannot write `x instanceof MyType` when `MyType` is a plain `type` alias or `interface`; those are erased and have no runtime value. For plain object shapes, use the `in` operator from the previous lesson, or a discriminant tag.

One more caveat: `instanceof` compares against *this* realm's constructor. A `Date` created in another frame, worker, or VM context has a different `Date` and will answer `false`, which is a rare but real source of bugs in multi-realm code.

```quiz
id: io-right-side
question: "What goes on the right of `instanceof` to narrow `a: Dog | Cat` to `Dog`?"
options:
  - text: "The class itself: `a instanceof Dog`"
    correct: true
  - "The string `\"Dog\"`: `a instanceof \"Dog\"`"
  - "`typeof Dog`"
  - "The instance: `a instanceof new Dog()`"
explain: "`instanceof` takes a constructor on the right. `a instanceof Dog` checks whether `Dog.prototype` is on `a`'s chain. A string or an instance there is a type error or a runtime error."
```

```quiz
id: io-type-alias
question: "Why can't you write `x instanceof Point` when `type Point = { x: number; y: number }`?"
options:
  - text: "A `type` alias has no runtime value — `instanceof` needs a real constructor"
    correct: true
  - "`Point` is spelled wrong"
  - "`instanceof` only works on primitives"
  - "You can; it narrows the same as a class"
explain: "Type aliases and interfaces are erased before the code runs, so there is no `Point` value for `instanceof` to test against. Use `in` or a discriminant tag to narrow plain object shapes; `instanceof` is for classes and constructors."
```

```mistakes
- **Putting a string or a type alias on the right.** `instanceof` needs a constructor value. `x instanceof "Date"` or `x instanceof SomeInterface` does not work — use the class, or switch to `in`.
- **Forgetting subclasses match the parent.** `new Puppy() instanceof Dog` is true. If you truly need the exact class, compare `a.constructor === Dog` instead — but you rarely do.
- **Relying on `instanceof` across realms.** A value from another iframe or worker fails `instanceof` against your local constructor even when it is "the same kind". Use a structural check there.
- **Using `instanceof` on a plain data object.** Objects from `JSON.parse` are plain `Object`s, not instances of your class, so `instanceof YourClass` is false. Validate the shape instead (see [[runtime-validation]]).
```

## Practice

```task
id: io-speak
title: Narrow two classes with instanceof
goal: |
  Work in `~/lab/narrowing/instanceof`. Write `speak.ts` with a `class Dog` whose `bark()` returns `"woof"`, a `class Cat` whose `meow()` returns `"meow"`, and a function `speak(a: Dog | Cat): string` that returns `a.bark()` for a dog and `a.meow()` for a cat. Narrow with `a instanceof Dog`.

  Confirm it type-checks with `tsc --noEmit speak.ts`, then print `speak(new Dog())` and `speak(new Cat())`:

  ```
  woof
  meow
  ```
setup: |
  mkdir -p /home/learner/lab/narrowing/instanceof
hints:
  - 'Guard with `if (a instanceof Dog) { return a.bark() }`.'
  - 'After the guard, `a` is a `Cat`; return `a.meow()`.'
  - 'The right-hand side of `instanceof` is the class `Dog`, not the string `"Dog"`.'
checks:
  - name: The function type-checks
    run: cd /home/learner/lab/narrowing/instanceof && tsc --noEmit speak.ts && echo clean
    expect: clean
  - name: Each animal speaks
    run: cd /home/learner/lab/narrowing/instanceof && node speak.ts
    expect: |
      woof
      meow
  - name: It narrows with instanceof
    run: cd /home/learner/lab/narrowing/instanceof && grep -Eq 'a instanceof Dog' speak.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/narrowing/instanceof
  cat > speak.ts <<'EOF'
  class Dog {
    bark(): string { return "woof" }
  }
  class Cat {
    meow(): string { return "meow" }
  }
  function speak(a: Dog | Cat): string {
    if (a instanceof Dog) {
      return a.bark()
    }
    return a.meow()
  }
  console.log(speak(new Dog()))
  console.log(speak(new Cat()))
  EOF
  tsc --noEmit speak.ts && echo clean
  node speak.ts
```

```task
id: io-date
title: Accept a Date or its text
goal: |
  Still in `~/lab/narrowing/instanceof`, write `stamp.ts` with a function `stamp(x: Date | string): string` that returns `"at " + x.toISOString()` when `x` is a `Date` and `"text " + x` when it is a string. Narrow with `x instanceof Date`.

  Print `stamp(new Date("2000-01-01T00:00:00.000Z"))` and `stamp("hello")`:

  ```
  at 2000-01-01T00:00:00.000Z
  text hello
  ```
setup: |
  mkdir -p /home/learner/lab/narrowing/instanceof
hints:
  - 'Guard with `if (x instanceof Date) { return "at " + x.toISOString() }`.'
  - 'After the guard, `x` is a `string`; return `"text " + x`.'
  - '`toISOString()` is a `Date` method, so it is only available after the `instanceof` narrows `x`.'
checks:
  - name: The function type-checks
    run: cd /home/learner/lab/narrowing/instanceof && tsc --noEmit stamp.ts && echo clean
    expect: clean
  - name: Both inputs are handled
    run: cd /home/learner/lab/narrowing/instanceof && node stamp.ts
    expect: |
      at 2000-01-01T00:00:00.000Z
      text hello
solution: |
  cd ~/lab/narrowing/instanceof
  cat > stamp.ts <<'EOF'
  function stamp(x: Date | string): string {
    if (x instanceof Date) {
      return "at " + x.toISOString()
    }
    return "text " + x
  }
  console.log(stamp(new Date("2000-01-01T00:00:00.000Z")))
  console.log(stamp("hello"))
  EOF
  tsc --noEmit stamp.ts && echo clean
  node stamp.ts
```
