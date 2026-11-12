---
id: decorator-factories
title: "Decorator factories"
summary: "A decorator is a fixed function — it cannot take arguments of its own, because the `@name` syntax calls it for you with `(value, context)`. To parameterise one, you write a factory: an ordinary function that takes your configuration and *returns* a decorator, applied as `@factory(args)`. The returned decorator closes over the configuration, so `@defaultTo(\"guest\")` and `@defaultTo(\"none\")` are the same factory producing two different decorators. This lesson builds a field-decorator factory and a class-decorator factory, pins down the one-character difference between `@bound` (a plain decorator) and `@withTag(\"v1\")` (a factory call), and uses `context.addInitializer` inside a method decorator to bind a method per instance — the per-instance side of the initializer hook."
minutes: 25
objectives:
  - "Write a factory that returns a decorator, applied as `@factory(args)`"
  - "Close over configuration so one factory makes many decorators"
  - "Tell a plain decorator (`@name`) from a factory call (`@name(...)`)"
  - "Bind a method per instance with `context.addInitializer`"
sources:
  - title: "TypeScript 5.0 release notes: Decorators"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html#decorators
  - title: "TC39 decorators: proposal README"
    url: https://github.com/tc39/proposal-decorators#intro
resources:
  - title: "TypeScript Handbook: Decorator Factories"
    url: https://www.typescriptlang.org/docs/handbook/decorators.html#decorator-factories
    kind: docs
    note: "The handbook's definition of a decorator factory: a function that returns the decorator expression, called with arguments at the application site. The shape is identical in the standard model."
  - title: "MDN: Closures"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Closures
    kind: reference
    note: "A factory's returned decorator reads the factory's arguments through a closure. MDN's closures guide is the mechanism that makes `@defaultTo(\"guest\")` remember `\"guest\"`."
---

## A decorator cannot take arguments — a factory can

When you write `@trace` on a method, the runtime calls `trace(value, context)` for you. There is no slot for arguments of your own: `@trace("loudly")` would mean "call `trace("loudly")`, and use *whatever it returns* as the decorator." That is the whole trick. A **decorator factory** is a function you call at the application site; it takes your configuration and returns the actual decorator:

```console runnable
$ mkdir -p ~/lab/decorators-and-metadata/decorator-factories

$ cd ~/lab/decorators-and-metadata/decorator-factories

$ cat > defaults.ts <<'EOF'
function defaultTo(fallback: string) {
  return function (value: undefined, context: ClassFieldDecoratorContext) {
    return function (initial: string) {
      return initial === "" ? fallback : initial
    }
  }
}

class User {
  @defaultTo("guest") name = ""
  @defaultTo("none") role = "admin"
}

const u = new User()
console.log(u.name)
console.log(u.role)
EOF

$ tsx defaults.ts
guest
admin
```

`defaultTo` is the factory. `@defaultTo("guest")` calls it with `"guest"`, and the field decorator it returns closes over that fallback. So `name`, which starts `""`, becomes `guest`; `role`, which starts `"admin"`, keeps `admin` because it is not empty. The *same* factory, called with `"none"`, produced a different decorator for `role`. One factory, two configured decorators, each remembering its own fallback through a closure.

Count the layers, because there are three functions nested here: the factory (`defaultTo`), the decorator it returns (the `(value, context)` one), and the initializer *that* returns (the `(initial)` one). The factory runs once per application site; the decorator runs once when the class is defined; the initializer runs once per instance.

## `@name` versus `@name(...)`: one character, two meanings

This is the distinction to burn in:

```text
@bound          a plain decorator — the runtime calls bound(value, context)
@withTag("v1")  a factory call — withTag("v1") runs first, and ITS RESULT is the decorator
```

`@bound` names a function that *is* a decorator. `@withTag("v1")` names a function that *returns* a decorator and calls it with `"v1"`. Writing `@withTag` without the parentheses would hand the factory itself to the runtime as the decorator — and the factory's signature is wrong for that, so the compiler rejects it. Writing `@bound()` would try to call `bound` as a factory and use its return value, which is `undefined` — also wrong. The parentheses are not decoration; they are the difference between a decorator and a factory.

```quiz
id: df-factory-shape
question: "What is the shape of a decorator factory?"
options:
  - text: "A function that takes configuration and returns a decorator, applied as `@factory(args)`"
    correct: true
  - "A decorator that takes extra arguments after `value` and `context`"
  - "A class whose instances are decorators"
  - "A decorator marked with the `factory` keyword"
explain: "The `@name` syntax calls a plain decorator with `(value, context)` and leaves no room for your own arguments. A factory is a separate function you call yourself at the site — `@factory(args)` — and it returns the real decorator, which closes over `args`."
```

## A class-decorator factory, with per-instance binding

Factories work at every level. Here `withTag` is a class-decorator factory that stamps a configurable `tag` onto the class, and `bound` is a *plain* method decorator — no factory — that uses `addInitializer` to bind the method to each instance, so the method keeps its `this` even when pulled off the object:

```console runnable
$ cd ~/lab/decorators-and-metadata/decorator-factories

$ cat > button.ts <<'EOF'
function bound(value: Function, context: ClassMethodDecoratorContext) {
  const name = context.name
  context.addInitializer(function (this: any) {
    this[name] = this[name].bind(this)
  })
}

function withTag(tag: string) {
  return function <T extends new (...args: any[]) => any>(value: T, context: ClassDecoratorContext): T {
    return class extends value {
      tag = tag
    }
  }
}

@withTag("v1")
class Button {
  label = "ok"

  @bound
  click() {
    return this.label
  }
}

const b = new Button() as Button & { tag: string }
console.log(b.tag)
const fn = b.click
console.log(fn())
EOF

$ tsx button.ts
v1
ok
```

Two results. `b.tag` is `v1`: the factory `withTag("v1")` returned a class decorator that extended `Button` with `tag = "v1"`. And `fn()` prints `ok` even though `fn` is `b.click` pulled off the instance into a bare variable — normally that loses `this`, and `this.label` would throw. It works because `@bound` registered an initializer that runs for each `Button` and reassigns `this.click = this.click.bind(this)`, pinning the method to its instance. That is the **per-instance** face of `addInitializer`: on a method or field decorator it runs once per object, which is where instance-specific setup like binding belongs.

Notice `bound` is applied as `@bound` with no parentheses — it is a plain decorator — while `withTag` is applied as `@withTag("v1")` — a factory call. Both patterns sit in the same class, and the parentheses are the only syntactic tell.

```quiz
id: df-addinitializer-instance
question: "In `button.ts`, why does `fn()` still work after `const fn = b.click` pulls the method off the instance?"
options:
  - text: "`@bound` added a per-instance initializer that rebinds `this.click` to the instance, so the detached reference keeps its `this`"
    correct: true
  - "Methods in TypeScript are always bound to their instance automatically"
  - "`withTag` bound the method when it extended the class"
  - "`fn()` reads `this` from the module's global scope"
explain: "A detached method normally loses `this`. The `bound` decorator uses `context.addInitializer` — which on a method decorator runs per instance — to set `this.click = this.click.bind(this)` on each `Button`, so the method stays attached to its object."
```

```mistakes
- **Forgetting the parentheses on a factory.** `@withTag` passes the factory itself as the decorator; you want `@withTag("v1")`, which calls it and uses the returned decorator.
- **Adding parentheses to a plain decorator.** `@bound()` calls `bound` as a factory and uses its return value (here `undefined`). A plain decorator is applied as `@bound`.
- **Expecting the factory to re-run per instance or per call.** The factory runs once, where you write `@factory(args)`. It returns the decorator, which runs at class definition; only the innermost initializer runs per instance.
- **Closing over a mutable variable.** The returned decorator captures the factory's arguments by reference. If you reuse and mutate a variable between applications, every decorator sees the latest value — pass a fresh value each time.
```

## Practice

```task
id: df-retry
title: A method-decorator factory that repeats a call
goal: |
  Work in `~/lab/decorators-and-metadata/decorator-factories`. Write
  `repeat.ts` with a method-decorator factory `repeat(times: number)` that
  returns a method decorator. The returned decorator wraps the method so it
  runs the original `times` times in a row and returns the result of the
  last run.

  Apply `@repeat(3)` to a `ping(): string` method on a class `Server` that
  increments a `count` field (starting at `0`) and returns
  `"count=" + this.count`. Construct a `new Server()`, call `ping()` once,
  and print the result.

  Because `@repeat(3)` runs the body three times, `count` ends at `3`.
  Running it with `tsx` must print exactly:

  ```
  count=3
  ```
setup: |
  mkdir -p /home/learner/lab/decorators-and-metadata/decorator-factories
hints:
  - 'Type the decorator generic over the method: `function <T extends (...args: any[]) => any>(value: T, context: ClassMethodDecoratorContext): T`, and cast the returned wrapper `as T` — otherwise the wrapper''s return type will not match `ping`''s and you get `TS1270`.'
  - 'The returned wrapper loops `times` times calling `value.apply(this, args)`, keeping the last result to return.'
  - 'Apply it with parentheses: `@repeat(3)` above `ping()`.'
checks:
  - name: The file type-checks
    run: cd /home/learner/lab/decorators-and-metadata/decorator-factories && tsc --noEmit repeat.ts && echo ok
    expect: ok
  - name: It applies the factory with an argument
    run: cd /home/learner/lab/decorators-and-metadata/decorator-factories && grep -qE '@repeat\(3\)' repeat.ts && echo ok
    expect: ok
  - name: Running it shows the count reached three
    run: cd /home/learner/lab/decorators-and-metadata/decorator-factories && tsx repeat.ts
    expect: "count=3"
solution: |
  cd ~/lab/decorators-and-metadata/decorator-factories
  cat > repeat.ts <<'EOF'
  function repeat(times: number) {
    return function <T extends (...args: any[]) => any>(value: T, context: ClassMethodDecoratorContext): T {
      return function (this: unknown, ...args: any[]) {
        let result: any
        for (let i = 0; i < times; i++) {
          result = value.apply(this, args)
        }
        return result
      } as T
    }
  }

  class Server {
    count = 0
    @repeat(3)
    ping(): string {
      this.count += 1
      return "count=" + this.count
    }
  }

  const s = new Server()
  console.log(s.ping())
  EOF
  tsx repeat.ts
```
