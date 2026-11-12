---
id: method-and-field-decorators
title: "Method and field decorators"
summary: "Below the class level, each kind of decorator gets a different `value` and returns a different thing. A method decorator gets the method function and returns a replacement, so it can wrap the call — log it, time it, guard it — and still delegate to the original. A field decorator gets `undefined` (a field has no value yet) and returns an initializer function that transforms the field's starting value. An accessor decorator gets the getter or setter and returns a replacement, so a setter can validate on every write. This lesson writes all three against one class, then reads the shared `context` — its `kind`, `name`, `static` and `private` flags — to show how a single decorator can tell what it is attached to and adapt."
minutes: 28
objectives:
  - "Wrap a method by returning a replacement function from a method decorator"
  - "Transform a field's initial value with a field decorator's returned initializer"
  - "Validate writes with a setter (accessor) decorator"
  - "Read `context.kind`, `name`, `static` and `private`"
  - "Explain why a field decorator's `value` is `undefined`"
sources:
  - title: "TypeScript 5.0 release notes: Decorators"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html#decorators
  - title: "TC39 decorators: proposal README"
    url: https://github.com/tc39/proposal-decorators#detailed-design
resources:
  - title: "TypeScript Handbook: Method Decorators"
    url: https://www.typescriptlang.org/docs/handbook/decorators.html#method-decorators
    kind: docs
    note: "The handbook's method and accessor decorator sections. Its examples are in the legacy model, but the idea of wrapping the original and returning a replacement carries straight over to the standard decorators."
  - title: "MDN: Property accessors"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Property_accessors
    kind: reference
    note: "How getters and setters are reached. An accessor decorator replaces one of these, so the semantics MDN lays out — a setter runs on assignment — are what the decorator hooks into."
---

## A method decorator wraps the method

A method decorator's `value` is the method function. Return a new function and it takes the method's place; call the original from inside and you have wrapped it. This is how logging, timing and access checks are added without touching the method body:

```console runnable
$ mkdir -p ~/lab/decorators-and-metadata/method-and-field-decorators

$ cd ~/lab/decorators-and-metadata/method-and-field-decorators

$ cat > trace.ts <<'EOF'
function trace(value: Function, context: ClassMethodDecoratorContext) {
  return function (this: unknown, ...args: unknown[]) {
    console.log("call " + String(context.name))
    return value.apply(this, args)
  }
}

class Account {
  name = "ada"
  @trace
  greet() {
    return "hi " + this.name
  }
}

const a = new Account()
console.log(a.greet())
EOF

$ tsx trace.ts
call greet
hi ada
```

Follow the two lines. Calling `a.greet()` runs the *replacement* function `trace` returned, which prints `call greet` and then calls `value.apply(this, args)` — the original `greet`, with the right `this` — whose result `hi ada` is returned and printed. The wrapper logged the call and still produced the real answer. `value.apply(this, args)` is the standard way to forward the call: `this` keeps the instance, `args` forwards every argument.

The replacement must take over `this` correctly, which is why it is a normal `function` (not an arrow) and forwards `this`. An arrow would capture the wrong `this` and `this.name` would break.

## A field decorator transforms the initial value

A field has no function to hand you, so a field decorator's `value` is `undefined`. What it returns is an **initializer**: a function that receives the field's starting value and returns the value to actually store. Use it to normalise or default a field:

```console runnable
$ cd ~/lab/decorators-and-metadata/method-and-field-decorators

$ cat > upper.ts <<'EOF'
function upper(value: undefined, context: ClassFieldDecoratorContext) {
  return function (initial: string) {
    return initial.toUpperCase()
  }
}

class User {
  @upper name = "ada"
}

const u = new User()
console.log(u.name)
EOF

$ tsx upper.ts
ADA
```

The field is written `name = "ada"`, but `u.name` is `ADA`. The decorator's returned initializer ran with `"ada"` as its `initial` and returned `"ADA"`, and that is what the instance stored. The initializer runs **per instance**, each time a `User` is built, so every `User` gets its name upper-cased. Note the `value: undefined` parameter — it is a reminder that there is no field value to receive at decoration time; the value only exists per instance, which is exactly what the initializer is handed.

```quiz
id: mfd-field-undefined
question: "Why is a field decorator's `value` parameter `undefined`, and what does the function it returns do?"
options:
  - text: "A field has no value at decoration time, so `value` is `undefined`; the returned initializer runs per instance and transforms the field's starting value"
    correct: true
  - "`value` is the field's type, and the returned function renames the field"
  - "`value` is always `undefined` for every kind of decorator"
  - "The returned function runs once and replaces the whole class"
explain: "Unlike a method, a field has nothing to pass at definition time, so `value` is `undefined`. The decorator returns an initializer that the runtime calls for each instance with the field's initial value, returning the value to store."
```

## An accessor decorator guards a getter or setter

Put a decorator on a `get` or `set` accessor and its `value` is that accessor function; return a replacement to wrap it. A setter decorator is the natural home for validation, because the replacement runs on every assignment:

```console runnable
$ cd ~/lab/decorators-and-metadata/method-and-field-decorators

$ cat > clamp.ts <<'EOF'
function clamp(value: (v: number) => void, context: ClassSetterDecoratorContext) {
  return function (this: unknown, v: number) {
    value.call(this, Math.max(0, v))
  }
}

class Dial {
  #level = 0
  get level() {
    return this.#level
  }
  @clamp set level(v: number) {
    this.#level = v
  }
}

const d = new Dial()
d.level = -5
console.log(d.level)
d.level = 7
console.log(d.level)
EOF

$ tsx clamp.ts
0
7
```

Writing `d.level = -5` runs the replacement setter, which clamps `-5` up to `0` before calling the original setter, so `d.level` reads back `0`. Writing `7` is in range and passes through, so `d.level` reads `7`. The validation lives in one place — the decorator — and every assignment to `level`, anywhere, goes through it. `value.call(this, ...)` forwards to the original setter with the instance as `this`, the same forwarding pattern the method wrapper used.

## Reading the context: what am I attached to?

Each decorator gets a `context` describing the member. The shared fields are `kind` (which sort of member), `name`, `static` (is it on the class rather than instances), and `private` (is it a `#` member). One decorator can read these and adapt. Here one function is attached to a field, an instance method and a static method, and prints what the context reports:

```console runnable
$ cd ~/lab/decorators-and-metadata/method-and-field-decorators

$ cat > ctx.ts <<'EOF'
function show(value: unknown, context: ClassMethodDecoratorContext | ClassFieldDecoratorContext) {
  console.log(context.kind + " " + String(context.name) + " static=" + context.static + " private=" + context.private)
  return undefined as any
}

class Demo {
  @show count = 0

  @show
  run() {}

  @show static version() {}
}

void Demo
EOF

$ tsx ctx.ts
method version static=true private=false
method run static=false private=false
field count static=false private=false
```

Three lines, one per decorated member. The order is not the source order: the runtime applies decorators by kind — methods and accessors before fields, static before instance — so the static method `version` prints first, the instance method `run` next, and the field `count` last. Read each line by its `kind`: `version` is a `method` that *is* static (`static=true`), because it is declared `static version()`. `run` is a `method` and an instance one (`static=false`). `count` is a `field`, neither static nor private. A decorator that behaves differently on static versus instance members, or that only makes sense on a method, reads exactly these flags to decide — and its parameter type (`ClassMethodDecoratorContext`, `ClassFieldDecoratorContext`, or a union) is how the compiler keeps it honest about which kinds it accepts.

```quiz
id: mfd-method-wrap
question: "A method decorator returns `function (...args) { log(); return value.apply(this, args) }`. Why `value.apply(this, args)` rather than `value(...args)`?"
options:
  - text: "`apply(this, args)` forwards the instance as `this` and all arguments, so the wrapped method still sees the right receiver"
    correct: true
  - "`value(...args)` does not exist in TypeScript"
  - "`apply` makes the method run at definition time"
  - "It is only a style choice; both behave identically"
explain: "The replacement function must call the original with the same `this` the method would have had. `value.apply(this, args)` passes the current instance as the receiver and forwards every argument; a bare `value(...args)` would lose `this`."
```

```mistakes
- **Using an arrow function for the wrapper.** An arrow captures the surrounding `this`, not the instance. Method and setter wrappers must be `function` expressions that forward `this` via `apply` or `call`.
- **Returning a value from a field decorator that is not an initializer.** A field decorator returns a function `(initial) => stored`. Returning anything else is rejected; returning nothing leaves the field as written.
- **Expecting `value` to be the field's value.** For a field decorator `value` is `undefined` — the value exists only per instance, inside the returned initializer.
- **Forgetting the initializer runs per instance.** A field initializer and any per-instance wrapping run for *every* object built, not once. Keep them cheap.
```

## Practice

```task
id: mfd-default
title: Default a field and count method calls
goal: |
  Work in `~/lab/decorators-and-metadata/method-and-field-decorators`. Write
  `log.ts` with two decorators:

  - `defaulted` — a field decorator whose returned initializer replaces an
    empty string with the word `anon` (if `initial` is `""`, store `anon`,
    otherwise store `initial`),
  - `counted` — a method decorator that wraps the method so that each call
    prints `tick` before running the original.

  Apply `defaulted` to a `name = ""` field and `counted` to a
  `greet(): string` method that returns `hello ` followed by `this.name`,
  on a class `Bot`. Construct a `new Bot()`, call `greet()` twice, printing
  each result.

  Running it with `tsx` must print exactly:

  ```
  tick
  hello anon
  tick
  hello anon
  ```
setup: |
  mkdir -p /home/learner/lab/decorators-and-metadata/method-and-field-decorators
hints:
  - 'The field decorator returns `function (initial: string) { return initial === "" ? "anon" : initial }`.'
  - 'The method decorator returns `function (this: unknown, ...args: unknown[]) { console.log("tick"); return value.apply(this, args) }`.'
  - 'Type the method decorator context as `ClassMethodDecoratorContext` and the field one as `ClassFieldDecoratorContext`.'
checks:
  - name: The file type-checks
    run: cd /home/learner/lab/decorators-and-metadata/method-and-field-decorators && tsc --noEmit log.ts && echo ok
    expect: ok
  - name: It defines both decorators
    run: cd /home/learner/lab/decorators-and-metadata/method-and-field-decorators && grep -qE '@defaulted' log.ts && grep -qE '@counted' log.ts && echo ok
    expect: ok
  - name: Running it ticks and greets twice with the default name
    run: cd /home/learner/lab/decorators-and-metadata/method-and-field-decorators && tsx log.ts
    expect: |
      tick
      hello anon
      tick
      hello anon
solution: |
  cd ~/lab/decorators-and-metadata/method-and-field-decorators
  cat > log.ts <<'EOF'
  function defaulted(value: undefined, context: ClassFieldDecoratorContext) {
    return function (initial: string) {
      return initial === "" ? "anon" : initial
    }
  }

  function counted(value: Function, context: ClassMethodDecoratorContext) {
    return function (this: unknown, ...args: unknown[]) {
      console.log("tick")
      return value.apply(this, args)
    }
  }

  class Bot {
    @defaulted name = ""
    @counted greet(): string {
      return "hello " + this.name
    }
  }

  const b = new Bot()
  console.log(b.greet())
  console.log(b.greet())
  EOF
  tsx log.ts
```
