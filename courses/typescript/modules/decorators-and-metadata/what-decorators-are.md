---
id: what-decorators-are
title: "What decorators are"
summary: "A decorator is an ordinary function you attach to a class or one of its members with an `@` prefix, and TypeScript runs it once, while the class is being defined, handing it the thing it decorates plus a `context` object that says what that thing is. Since TypeScript 5.0 the compiler implements the Stage-3 ECMAScript decorators — the standardised model that is on by default with no flag — which is a different shape from the old experimental decorators. This lesson shows the `@name` syntax on a class, the `(value, context)` signature every standard decorator shares, the fact that a decorator fires at definition time and not on each call, and the practical catch that `node file.ts` cannot run decorator syntax because stripping types is not the same as transforming them — so you reach for `tsx`, or compile the file first with `tsc`."
minutes: 24
objectives:
  - "Attach a decorator to a class with the `@name` syntax"
  - "Read the standard `(value, context)` decorator signature"
  - "Explain that a decorator runs once, at class-definition time"
  - "Run decorated code with `tsx`, or by compiling first with `tsc`"
  - "Explain why `node file.ts` cannot run decorator syntax directly"
sources:
  - title: "TypeScript 5.0 release notes: Decorators"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html#decorators
  - title: "TC39: Decorators proposal"
    url: https://github.com/tc39/proposal-decorators
resources:
  - title: "TypeScript Handbook: Decorators"
    url: https://www.typescriptlang.org/docs/handbook/decorators.html
    kind: docs
    note: "The handbook's decorators page. It still documents the older experimental model, so read it alongside the 5.0 release notes, which describe the standard decorators this lesson teaches."
  - title: "MDN: Classes"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes
    kind: reference
    note: "The class features decorators attach to — fields, methods and accessors. Worth a refresher, since a decorator's `context` reports which of these it is wrapping."
---

## A function that runs when the class is built

A **decorator** is a function. You attach it to a class, or to one of the class's members, by writing its name with an `@` in front, on the line above. When TypeScript builds the class — once, as the program starts, not each time you call a method — it runs your function and hands it two things: the item being decorated, and a `context` object describing that item.

Start with the smallest possible example, a decorator on a whole class:

```console runnable
$ mkdir -p ~/lab/decorators-and-metadata/what-decorators-are

$ cd ~/lab/decorators-and-metadata/what-decorators-are

$ cat > point.ts <<'EOF'
function logged<T extends new (...args: any[]) => any>(value: T, context: ClassDecoratorContext): T {
  console.log("decorating " + String(context.name))
  return value
}

@logged
class Point {
  x: number
  y: number
  constructor(x: number, y: number) {
    this.x = x
    this.y = y
  }
}

const p = new Point(1, 2)
console.log(p.x, p.y)
EOF

$ tsx point.ts
decorating Point
1 2
```

Read the output top to bottom. `decorating Point` prints **first**, before `1 2`, and before any `new Point(...)` runs. That is the whole idea: `@logged` fired while the class was being defined. The `console.log(p.x, p.y)` that prints `1 2` runs later, when you actually make a point. A decorator is setup code that runs once, at definition time.

The `@logged` line is the decorator **application**. The function `logged` is the decorator itself. It received the class — the `value` parameter — and a `context`, and it returned the class unchanged, so `Point` keeps working exactly as written.

## The two parameters every standard decorator gets

Every standard decorator has the same shape: it takes the thing being decorated, then a context object.

```text
function decorator(value, context) { ... }
```

- `value` is what you are decorating: the class itself for a class decorator, the method for a method decorator, and so on.
- `context` is a record the compiler fills in. Its `kind` says what sort of thing this is (`"class"`, `"method"`, `"field"`, `"getter"`, `"setter"`, `"accessor"`), its `name` is the member's name, and it carries a few more fields covered in later lessons.

TypeScript gives you a precise type for each context. A class decorator's context is `ClassDecoratorContext`; a method's is `ClassMethodDecoratorContext`; a field's is `ClassFieldDecoratorContext`. Annotating the parameter with the right one, as `point.ts` does, lets the compiler check that you use `context` correctly — reading `context.name` is fine, inventing `context.nonsense` is an error.

A class decorator may **return** a value. Return the class (or nothing) to leave it as is; return a different constructor to replace it. The next lesson, on class decorators, does exactly that. A decorator that returns nothing is purely observational, like `logged` above — it watched the class being defined and did not change it.

```quiz
id: wda-when-runs
question: "In the `point.ts` example, `decorating Point` prints before `1 2`. What does that tell you about when a class decorator runs?"
options:
  - text: "It runs once, when the class is defined — before any instance is created"
    correct: true
  - "It runs every time you construct a `Point`"
  - "It runs only when you read `p.x`"
  - "It runs after the whole program finishes"
explain: "A decorator is applied while the class is being built, as the module loads. Constructing instances happens later, which is why the decorator's log appears before the instance's values."
```

## These are the standard decorators

The decorators in this module are the **standard** ones: the ECMAScript (TC39) decorators proposal that reached Stage 3 and that TypeScript has implemented since version 5.0. They are on by default. You do not set `experimentalDecorators`, you do not add a flag — you just write `@name` and it works.

That matters because TypeScript had an *earlier*, different decorator feature for years, gated behind the `experimentalDecorators` option, with a different function signature. A lot of older code and many framework guides still use it. The two models look similar on the page but are not interchangeable, and the last lesson in this module lays the differences side by side. For now, hold onto one fact: everything here is the standard model, the `(value, context)` shape, no flag required.

## Running decorated code: use tsx, or compile first

You ran `point.ts` with `tsx` above, and it worked. Reaching straight for `node` does not:

A plain `node point.ts` only **strips** the type annotations and runs what is left. Stripping is not transforming: it deletes `: number` and `: string`, but a decorator is not a type annotation — it is syntax that has to be *compiled into* real work (the wiring that calls your decorator function). Node's strip-only mode cannot do that, so it refuses the file rather than run half of it. `tsx` does a full transform instead of a strip, which is why it runs decorated code directly.

The other route is to compile the file yourself and run the JavaScript that comes out:

```console runnable
$ cd ~/lab/decorators-and-metadata/what-decorators-are

$ tsc --target es2022 point.ts

$ node point.js
decorating Point
1 2
```

`tsc` turns `@logged` into ordinary JavaScript — a small block of generated wiring that calls `logged` with the class and a context — and writes `point.js`. That file is plain JavaScript with no decorator syntax left, so `node point.js` runs it and prints the same two lines. The generated wiring is machinery you rarely read, but it is there, and the later lessons show pieces of it where it helps.

Two working routes, then: `tsx file.ts` in one step, or `tsc` then `node file.js` in two. Both appear throughout this module; the one-step `tsx` is the default for trying something out.

```quiz
id: wda-node-fails
question: "Why does `node file.ts` run a file with plain type annotations but refuse a file that uses a decorator?"
options:
  - text: "Node strips types but does not transform code; a decorator is syntax that must be compiled into real wiring, which stripping cannot do"
    correct: true
  - "Decorators are a type annotation that node cannot parse"
  - "`node` is an older version of `tsx`"
  - "Node runs decorators only when the file ends in `.mts`"
explain: "Erasing `: number` leaves valid JavaScript. A decorator is not erasable — it stands for generated wiring that calls your function — so node's strip-only mode cannot produce runnable code. `tsx`, or a `tsc` compile, does the full transform."
```

```mistakes
- **Expecting a decorator to run on every call.** It runs once, at class-definition time. If you need per-call behaviour, the decorator must *wrap* the method and return a new function — covered in the method and field decorators lesson.
- **Running decorated code with plain `node file.ts`.** Stripping types is not transforming decorators; node refuses it. Use `tsx file.ts`, or `tsc` then `node file.js`.
- **Reaching for `experimentalDecorators`.** The standard decorators are on by default. Turning on the legacy flag opts into the *other*, older model with a different signature — covered in the last lesson of this module.
- **Forgetting the `context` parameter.** A standard decorator's second argument is not optional in the model; even when you ignore it, the function is called with `(value, context)`.
```

## Practice

```task
id: wda-first-decorator
title: Write and run your first class decorator
goal: |
  Work in `~/lab/decorators-and-metadata/what-decorators-are`. Write
  `greeter.ts` with a class decorator named `announce` that logs
  `announcing ` followed by the class name (using `context.name`), applied
  to a class `Greeter` that has a `hello()` method returning the string
  `hi`. After the class, construct a `new Greeter()`, and print its
  `hello()`.

  Running it with `tsx` must print exactly:

  ```
  announcing Greeter
  hi
  ```
setup: |
  mkdir -p /home/learner/lab/decorators-and-metadata/what-decorators-are
hints:
  - 'The decorator signature is `(value: T, context: ClassDecoratorContext)`; log `"announcing " + String(context.name)`.'
  - 'Apply it by writing `@announce` on the line above `class Greeter`.'
  - 'The decorator log prints first because it runs at definition time, before `new Greeter()`.'
checks:
  - name: The file type-checks
    run: cd /home/learner/lab/decorators-and-metadata/what-decorators-are && tsc --noEmit greeter.ts && echo ok
    expect: ok
  - name: It applies a decorator named announce
    run: cd /home/learner/lab/decorators-and-metadata/what-decorators-are && grep -qE '@announce' greeter.ts && echo ok
    expect: ok
  - name: Running it prints the announcement then the greeting
    run: cd /home/learner/lab/decorators-and-metadata/what-decorators-are && tsx greeter.ts
    expect: |
      announcing Greeter
      hi
solution: |
  cd ~/lab/decorators-and-metadata/what-decorators-are
  cat > greeter.ts <<'EOF'
  function announce<T extends new (...args: any[]) => any>(value: T, context: ClassDecoratorContext): T {
    console.log("announcing " + String(context.name))
    return value
  }

  @announce
  class Greeter {
    hello() {
      return "hi"
    }
  }

  const g = new Greeter()
  console.log(g.hello())
  EOF
  tsx greeter.ts
```

```task
id: wda-compile-route
title: Compile a decorated file and run the JavaScript
goal: |
  Still in `~/lab/decorators-and-metadata/what-decorators-are`, prove the
  compile route. Using the `greeter.ts` from the previous task, compile it
  with `tsc --target es2022 greeter.ts`, then run the emitted `greeter.js`
  with `node`.

  The point is that the emitted `.js` has no decorator syntax left and runs
  under plain `node`. Running `node greeter.js` must print:

  ```
  announcing Greeter
  hi
  ```
setup: |
  mkdir -p /home/learner/lab/decorators-and-metadata/what-decorators-are
hints:
  - 'Compile with `tsc --target es2022 greeter.ts`; it writes `greeter.js` next to the source.'
  - 'The emitted file is plain JavaScript, so `node greeter.js` runs it — no `tsx` needed.'
  - 'If `greeter.ts` does not exist yet, do the previous task first.'
checks:
  - name: Compiling produces a greeter.js with no decorator syntax
    run: cd /home/learner/lab/decorators-and-metadata/what-decorators-are && tsc --target es2022 greeter.ts && test -f greeter.js && echo ok
    expect: ok
  - name: The emitted JavaScript runs under node
    run: cd /home/learner/lab/decorators-and-metadata/what-decorators-are && node greeter.js
    expect: |
      announcing Greeter
      hi
solution: |
  cd ~/lab/decorators-and-metadata/what-decorators-are
  tsc --target es2022 greeter.ts
  node greeter.js
```
