---
id: what-decorators-are
title: "What decorators are"
summary: "A decorator is an ordinary function that you attach to a class or one of its members with an `@` prefix. It runs once, while the class is being defined, and receives the thing that it decorates plus a `context` object that says what that thing is. Since TypeScript 5.0, the compiler implements the Stage 3 ECMAScript decorators, the standard model that is on by default with no flag, which has a different shape from the old experimental decorators. This lesson shows the `@name` syntax on a class, the `(value, context)` signature that every standard decorator shares and the fact that a decorator runs at definition time and not on each call. It also shows the practical catch that `node file.ts` cannot run decorator syntax, because stripping types is not the same as transforming code, so you use `tsx` or compile the file first with `tsc`."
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
    note: "The decorators page of the handbook. It still documents the older experimental model, so read it together with the 5.0 release notes, which describe the standard decorators that this lesson teaches."
  - title: "MDN: Classes"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes
    kind: reference
    note: "The class features that decorators attach to, which are fields, methods and accessors. A quick review helps, because the `context` of a decorator reports which of these it wraps."
---

## A function that runs when the class is built

A *decorator* is a function. You attach it to a class, or to one of the members of a class, by writing its name with an `@` in front, on the line above. When the class definition runs, which happens once as the program loads and not each time you call a method, your function runs and receives two things. One is the item being decorated, and the other is a `context` object that describes that item.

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

Read the output from top to bottom. `decorating Point` prints first, before `1 2` and before any `new Point(...)` runs, because `@logged` ran while the class was being defined. The `console.log(p.x, p.y)` that prints `1 2` runs later, when you make a point. A decorator is setup code that runs once, at definition time.

The `@logged` line applies the decorator. The function `logged` is the decorator itself. It received the class as the `value` parameter, along with a `context`, and it returned the class unchanged, so `Point` keeps working as written.

## The two parameters every standard decorator gets

Every standard decorator has the same shape. It takes the thing being decorated and then a context object:

```text
function decorator(value, context) { ... }
```

- `value` is what you are decorating. It is the class itself for a class decorator, the method for a method decorator, and so on.
- `context` is an object that the runtime fills in. Its `kind` says what sort of thing this is, one of `"class"`, `"method"`, `"field"`, `"getter"`, `"setter"` and `"accessor"`. Its `name` is the name of the class or member, and it carries a few more fields that later lessons cover.

TypeScript gives you a precise type for each context. The context of a class decorator is `ClassDecoratorContext`, the context of a method decorator is `ClassMethodDecoratorContext`, and the context of a field decorator is `ClassFieldDecoratorContext`. Annotating the parameter with the right one, as `point.ts` does, lets the compiler check that you use `context` correctly. Reading `context.name` is fine, and reading a made-up `context.nonsense` is `TS2339: Property 'nonsense' does not exist on type 'ClassDecoratorContext<abstract new (...args: any) => any>'.`

A class decorator may return a value. Return the class, or nothing, to leave it as it is, and return a different constructor to replace it. The next lesson does that. A decorator that returns the class unchanged, like `logged` above, only observes. It watched the class being defined and did not change it.

```quiz
id: wda-when-runs
question: "In the `point.ts` example, `decorating Point` prints before `1 2`. What does that tell you about when a class decorator runs?"
options:
  - text: "It runs once, before any instance exists, because it is applied when the class is defined"
    correct: true
  - "It runs every time you construct a `Point`, because it wraps the constructor"
  - "It runs only when you read `p.x`, because decorators are lazy"
  - "It runs after the whole program finishes, because decorators are cleanup code"
explain: "A decorator is applied while the class is being built, as the module loads. Instances are created later, which is why the log of the decorator appears before the values of the instance."
```

## These are the standard decorators

The decorators in this module are the standard ones. They come from the ECMAScript decorators proposal of TC39, the committee that designs JavaScript. The proposal reached Stage 3, and TypeScript has implemented it since version 5.0. These decorators are on by default. You do not set `experimentalDecorators` or add any flag. You write `@name`, and it works.

That matters because TypeScript had an earlier, different decorator feature for years, behind the `experimentalDecorators` option and with a different function signature. A lot of older code and many framework guides still use it. The two models look similar on the page but are not interchangeable, and the last lesson in this module compares them side by side. For now, hold on to one fact. Everything here is the standard model, with the `(value, context)` shape and no flag.

## Running decorated code: use tsx, or compile first

You ran `point.ts` with `tsx` above, and it worked. Plain `node` does not:

```console
$ node point.ts
/home/learner/lab/decorators-and-metadata/what-decorators-are/point.ts:6
@logged
^

SyntaxError: Invalid or unexpected token
    at wrapSafe (node:internal/modules/cjs/loader:1861:18)
    at Module._compile (node:internal/modules/cjs/loader:1903:20)
    at Object..js (node:internal/modules/cjs/loader:2060:10)
    at Module.load (node:internal/modules/cjs/loader:1651:32)
    at Module._load (node:internal/modules/cjs/loader:1443:12)
    at wrapModuleLoad (node:internal/modules/cjs/loader:261:19)
    at Module.executeUserEntryPoint [as runMain] (node:internal/modules/run_main:154:5)
    at node:internal/main/run_main_module:33:47

Node.js v24.22.2
```

The first three lines point at line 6 of `point.ts`, with a caret under the `@` of `@logged`. Then comes the error itself, `SyntaxError: Invalid or unexpected token`. The lines that start with `at` are the functions of the Node module loader that were running, and they do not matter here. The last line is the Node version.

A plain `node point.ts` only strips the type annotations and hands the rest to the JavaScript engine. Stripping is not transforming. It deletes `: number` and `: string`, but a decorator is not a type annotation. It is JavaScript syntax from a proposal that the engine in Node 24 does not support yet, so the `@` is an unexpected token. To run it today, a tool must compile the decorator into plain code that calls your decorator function. `tsx` does a full transform instead of a strip, which is why it runs decorated code directly.

The other route is to compile the file yourself and run the JavaScript that comes out:

```console runnable
$ cd ~/lab/decorators-and-metadata/what-decorators-are

$ tsc --target es2022 point.ts

$ node point.js
decorating Point
1 2
```

`tsc` prints nothing and writes `point.js`. It turns `@logged` into ordinary JavaScript, a block of generated helper functions such as `__esDecorate` that call `logged` with the class and a context. That file has no decorator syntax left, so `node point.js` runs it and prints the same two lines. You rarely need to read the generated helpers, but they are there, and later lessons show parts of them where it helps.

So there are two working routes. `tsx file.ts` takes one step, and `tsc` followed by `node file.js` takes two. Both appear throughout this module, and the one-step `tsx` is the default for trying something out.

```quiz
id: wda-node-fails
question: "Why does `node file.ts` run a file with plain type annotations but refuse a file that uses a decorator?"
options:
  - text: "Node only strips types, because it does not transform code, and its engine does not support decorator syntax yet"
    correct: true
  - "Decorators are type annotations, because they describe the class to the checker"
  - "`node` is an old version of `tsx`, because both run `.ts` files"
  - "Node needs an `.mts` file, because decorators work only in ES modules"
explain: "Erasing `: number` leaves valid JavaScript. A decorator cannot be erased, because it stands for code that calls your function, and the engine in Node 24 does not understand `@` yet. So the stripped file is a `SyntaxError`. `tsx`, or a `tsc` compile, does the full transform."
```

```mistakes
- **Expecting a decorator to run on every call.** It runs once, at class definition time. If you need behavior on each call, the decorator must wrap the method and return a new function, which a later lesson in this module covers.
- **Running decorated code with plain `node file.ts`.** Stripping types does not transform decorators, and Node stops with a `SyntaxError` at the `@`. Use `tsx file.ts`, or `tsc` followed by `node file.js`.
- **Turning on `experimentalDecorators`.** The standard decorators are on by default. Turning on the legacy flag opts into the other, older model with a different signature, which the last lesson of this module covers.
- **Writing the legacy three-parameter signature.** A method decorator written as `(target, key, descriptor)` fails under standard decorators with `TS1241: Unable to resolve signature of method decorator when called as an expression.`, and the note under it says `The runtime will invoke the decorator with 2 arguments, but the decorator expects 3.` A standard decorator takes `(value, context)`.
```

## Practice

```task
id: wda-first-decorator
title: Write and run a class decorator
goal: |
  Work in `~/lab/decorators-and-metadata/what-decorators-are`. Write
  `greeter.ts` with a class decorator named `announce` that logs
  `announcing ` followed by the class name, from `context.name`. Apply it
  to a class `Greeter` that has a `hello()` method that returns the string
  `hi`. After the class, construct a `new Greeter()` and print its
  `hello()`.

  One check runs `tsc --noEmit greeter.ts`, which must report no errors.
  Another looks for `@announce` in `greeter.ts`. The output of
  `tsx greeter.ts` must be exactly:

  ```
  announcing Greeter
  hi
  ```
setup: |
  mkdir -p /home/learner/lab/decorators-and-metadata/what-decorators-are
hints:
  - 'The decorator signature is `(value: T, context: ClassDecoratorContext)`, and it logs `"announcing " + String(context.name)`.'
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
  Work in `~/lab/decorators-and-metadata/what-decorators-are`, with the
  `greeter.ts` from the previous task. Try the compile route. Compile the
  file with `tsc --target es2022 greeter.ts`, and then run the emitted
  `greeter.js` with `node`. The emitted `.js` has no decorator syntax left,
  so it runs under plain `node`.

  One check runs `tsc --target es2022 greeter.ts` and makes sure that
  `greeter.js` exists. The output of `node greeter.js` must be exactly:

  ```
  announcing Greeter
  hi
  ```
setup: |
  mkdir -p /home/learner/lab/decorators-and-metadata/what-decorators-are
hints:
  - 'Compile with `tsc --target es2022 greeter.ts`, which writes `greeter.js` next to the source.'
  - 'The emitted file is plain JavaScript, so `node greeter.js` runs it with no `tsx`.'
  - 'If `greeter.ts` does not exist yet, do the previous task first.'
checks:
  - name: Compiling writes greeter.js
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
