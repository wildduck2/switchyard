---
id: decorator-factories
title: "Decorator factories"
summary: "A decorator is a fixed function. It cannot take arguments of its own, because the `@name` syntax calls it for you with `(value, context)`. To give one parameters, you write a factory, an ordinary function that takes your configuration and returns a decorator, applied as `@factory(args)`. The returned decorator closes over the configuration, so `@defaultTo(\"guest\")` and `@defaultTo(\"none\")` are the same factory producing two different decorators. This lesson builds a factory for field decorators and a factory for class decorators. It explains the difference between `@bound`, a plain decorator, and `@withTag(\"v1\")`, a factory call, which is only the parentheses. It also uses `context.addInitializer` inside a method decorator to bind a method to each instance, which is the instance side of the initializer hook."
minutes: 25
objectives:
  - "Write a factory that returns a decorator, applied as `@factory(args)`"
  - "Close over configuration so one factory makes many decorators"
  - "Tell a plain decorator, `@name`, from a factory call, `@name(...)`"
  - "Bind a method to each instance with `context.addInitializer`"
sources:
  - title: "TypeScript 5.0 release notes: Decorators"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html#decorators
  - title: "TC39: Decorators proposal"
    url: https://github.com/tc39/proposal-decorators#intro
resources:
  - title: "TypeScript Handbook: Decorator Factories"
    url: https://www.typescriptlang.org/docs/handbook/decorators.html#decorator-factories
    kind: docs
    note: "The handbook definition of a decorator factory, a function that returns the decorator and is called with arguments where you apply it. The shape is the same in the standard model."
  - title: "MDN: Closures"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Closures
    kind: reference
    note: "The decorator that a factory returns reads the arguments of the factory through a closure. This guide explains the mechanism that lets `@defaultTo(\"guest\")` remember `\"guest\"`."
---

## A decorator cannot take arguments, but a factory can

When you write `@trace` on a method, the runtime calls `trace(value, context)` for you. There is no place for arguments of your own. `@trace("loudly")` means that `trace("loudly")` is called first, and whatever it returns is used as the decorator. A *decorator factory* is a function that you call where you apply the decorator. It takes your configuration and returns the actual decorator:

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

`defaultTo` is the factory. `@defaultTo("guest")` calls it with `"guest"`, and the field decorator that it returns closes over that fallback. So `name`, which starts as `""`, becomes `guest`. `role`, which starts as `"admin"`, keeps `admin` because it is not empty. The same factory, called with `"none"`, produced a different decorator for `role`. One factory made two decorators, and each one remembers its own fallback through a closure.

Count the layers, because there are three nested functions here. The first is the factory, `defaultTo`. The second is the decorator that it returns, the `(value, context)` one. The third is the initializer that the decorator returns, the `(initial)` one. The factory runs once at each place where you apply it, the decorator runs once when the class is defined, and the initializer runs once for each instance.

## `@name` and `@name(...)` mean different things

This is the distinction to remember:

```text
@bound          a plain decorator, so the runtime calls bound(value, context)
@withTag("v1")  a factory call, so withTag("v1") runs first and its result is the decorator
```

`@bound` names a function that is a decorator. `@withTag("v1")` calls a function that returns a decorator, with `"v1"` as the argument. Writing `@withTag` without the parentheses hands the factory itself to the runtime as the decorator. Its signature is wrong for that, so the compiler stops with `TS1238: Unable to resolve signature of class decorator when called as an expression.`, and the note under it says `Argument of type 'typeof Button' is not assignable to parameter of type 'string'.` Writing `@bound()` calls `bound` with no arguments, which fails with `TS2554: Expected 2 arguments, but got 0.` The parentheses are the difference between a decorator and a factory.

```quiz
id: df-factory-shape
question: "What is the shape of a decorator factory?"
options:
  - text: "A function that returns a decorator, because `@factory(args)` calls it and uses the result"
    correct: true
  - "A decorator with extra parameters after `context`, because the runtime passes your arguments there"
  - "A class whose instances are decorators, because `@` calls `new` on it"
  - "A decorator marked with a `factory` keyword, because TypeScript needs to know which kind it is"
explain: "The `@name` syntax calls a plain decorator with `(value, context)` and leaves no room for your own arguments. A factory is a separate function that you call yourself where you apply it, as in `@factory(args)`, and it returns the real decorator, which closes over `args`."
```

## A class decorator factory, with binding for each instance

Factories work at every level. Here `withTag` is a factory for class decorators that adds a `tag` field with the value you pass. `bound` is a plain method decorator with no factory. It uses `addInitializer` to bind the method to each instance, so the method keeps its `this` even when it is taken off the object:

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

There are two results. `b.tag` is `v1`, because the factory `withTag("v1")` returned a class decorator that extended `Button` with `tag = "v1"`. `fn()` prints `ok` even though `fn` is `b.click`, taken off the instance into a plain variable. Normally that loses `this`. Without `@bound`, the call throws `TypeError: Cannot read properties of undefined (reading 'label')`, because class code is strict mode and `this` is `undefined` in a detached call. It works because `@bound` registered an initializer that runs for each `Button` and runs `this.click = this.click.bind(this)`, which ties the method to its instance. That is the instance side of `addInitializer`. On a decorator for an instance method or field, it runs once for each object, which is where setup for each instance, such as binding, belongs.

`bound` is applied as `@bound` with no parentheses, because it is a plain decorator, while `withTag` is applied as `@withTag("v1")`, because it is a factory. Both patterns sit in the same class, and the parentheses are the only visible difference.

```quiz
id: df-addinitializer-instance
question: "In `button.ts`, why does `fn()` still work after `const fn = b.click` pulls the method off the instance?"
options:
  - text: "Because `@bound` added an initializer that binds `this.click` to each instance, so the detached reference keeps its `this`"
    correct: true
  - "Because methods in TypeScript are bound to their instance automatically"
  - "Because `withTag` bound the method when it extended the class"
  - "Because `fn()` reads `this` from the global scope of the module"
explain: "A detached method normally loses `this`. The `bound` decorator uses `context.addInitializer`, which runs for each instance on a method decorator, to set `this.click = this.click.bind(this)` on each `Button`, so the method stays tied to its object."
```

```mistakes
- **Forgetting the parentheses on a factory.** `@withTag` passes the factory itself as the decorator, which is `TS1238`. You want `@withTag("v1")`, which calls the factory and uses the returned decorator.
- **Adding parentheses to a plain decorator.** `@bound()` calls `bound` with no arguments, which is `TS2554`. A plain decorator is applied as `@bound`.
- **Expecting the factory to run again for each instance or call.** The factory runs once, where you write `@factory(args)`. It returns the decorator, which runs when the class is defined. Only the innermost initializer runs for each instance.
- **Passing a shared object that you change later.** A factory receives an object argument itself, not a copy. If the decorator reads from it inside an initializer, the read happens as each instance is built, so a later change to the object shows up in new instances. Copy the values that you need inside the factory.
```

## Practice

```task
id: df-retry
title: A method decorator factory that repeats a call
goal: |
  Work in `~/lab/decorators-and-metadata/decorator-factories`. Write
  `repeat.ts` with a factory `repeat(times: number)` that returns a method
  decorator. The returned decorator wraps the method, so that it runs the
  original `times` times in a row and returns the result of the last run.

  On a class `Server`, apply `@repeat(3)` to a `ping(): string` method that
  increments a `count` field, which starts at `0`, and returns
  `"count=" + this.count`. Construct a `new Server()`, call `ping()` once
  and print the result. Because `@repeat(3)` runs the body three times,
  `count` ends at `3`.

  One check runs `tsc --noEmit repeat.ts`, which must report no errors.
  Another looks for `@repeat(3)` in `repeat.ts`. The output of
  `tsx repeat.ts` must be exactly:

  ```
  count=3
  ```
setup: |
  mkdir -p /home/learner/lab/decorators-and-metadata/decorator-factories
hints:
  - 'Make the decorator generic over the method, as in `function <T extends (...args: any[]) => any>(value: T, context: ClassMethodDecoratorContext): T`, and cast the returned wrapper `as T`. Without the cast, the `return` fails with `TS2322`, because the compiler cannot prove that the wrapper is the same type `T`.'
  - 'The returned wrapper loops `times` times, calls `value.apply(this, args)` each time and returns the last result.'
  - 'Apply it with parentheses, as `@repeat(3)` above `ping()`.'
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
