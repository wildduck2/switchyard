---
id: method-and-field-decorators
title: "Method and field decorators"
summary: "Below the class level, each kind of decorator gets a different `value` and returns a different thing. A method decorator gets the method function and returns a replacement, so it can wrap the call to log it, time it or guard it, and still pass the call on to the original. A field decorator gets `undefined`, because a field has no value yet, and returns an initializer function that transforms the starting value of the field. A getter or setter decorator gets that function and returns a replacement, so a setter can validate every write. This lesson writes all three, and then reads the shared `context`, with its `kind`, `name`, `static` and `private` fields, to show how a single decorator can tell what it is attached to and adapt."
minutes: 28
objectives:
  - "Wrap a method by returning a replacement function from a method decorator"
  - "Transform the initial value of a field with the initializer that a field decorator returns"
  - "Validate writes with a setter decorator"
  - "Read `context.kind`, `name`, `static` and `private`"
  - "Explain why the `value` of a field decorator is `undefined`"
sources:
  - title: "TypeScript 5.0 release notes: Decorators"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html#decorators
  - title: "TC39: Decorators proposal, detailed design"
    url: https://github.com/tc39/proposal-decorators#detailed-design
resources:
  - title: "TypeScript Handbook: Method Decorators"
    url: https://www.typescriptlang.org/docs/handbook/decorators.html#method-decorators
    kind: docs
    note: "The handbook sections on method and accessor decorators. The examples use the legacy model, but the idea of wrapping the original and returning a replacement carries over directly to the standard decorators."
  - title: "MDN: Property accessors"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Property_accessors
    kind: reference
    note: "How properties, getters and setters are read and written. A setter decorator replaces a setter, so it relies on the rule that MDN describes, which is that a setter runs on assignment."
---

## A method decorator wraps the method

The `value` of a method decorator is the method function. Return a new function, and it takes the place of the method. Call the original from inside, and you have wrapped it. This is how logging, timing and access checks are added without touching the body of the method:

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

Follow the two lines. Calling `a.greet()` runs the replacement function that `trace` returned. It prints `call greet` and then calls `value.apply(this, args)`, which is the original `greet` with the right `this`. Its result, `hi ada`, is returned and printed. The wrapper logged the call and still produced the real answer. `value.apply(this, args)` is the standard way to pass the call on, because `this` keeps the instance and `args` passes every argument.

The replacement must pass `this` on correctly, which is why it is a normal `function` and not an arrow function. An arrow function keeps the `this` of the decorator, not the instance. Written as an arrow, the wrapper fails to compile with `TS2683: 'this' implicitly has type 'any' because it does not have a type annotation.`, and under `tsx` the call prints `hi undefined`.

## A field decorator transforms the initial value

A field has no function to hand you, so the `value` of a field decorator is `undefined`. What it returns is an *initializer*, a function that receives the starting value of the field and returns the value to store. Use it to normalize a field or give it a default:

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

The field is written `name = "ada"`, but `u.name` is `ADA`. The initializer that the decorator returned ran with `"ada"` as its `initial` and returned `"ADA"`, and that is what the instance stored. The initializer runs once for each instance, each time a `User` is built, so every `User` gets its name in uppercase. Note the `value: undefined` parameter. It is a reminder that there is no field value to receive at decoration time. The value exists only in each instance, which is what the initializer receives.

```quiz
id: mfd-field-undefined
question: "Why is a field decorator's `value` parameter `undefined`, and what does the function it returns do?"
options:
  - text: "`value` is `undefined` because a field has no value at decoration time, and the returned initializer transforms the starting value in each instance"
    correct: true
  - "`value` is the type of the field, because the returned function renames the field"
  - "`value` is `undefined` for every decorator, because decorators receive no value"
  - "The returned function replaces the whole class, because it runs once at definition time"
explain: "Unlike a method, a field has nothing to pass at definition time, so `value` is `undefined`. The decorator returns an initializer that the runtime calls for each instance with the initial value of the field, and the initializer returns the value to store."
```

## A setter decorator guards every write

Put a decorator on a `get` or `set` accessor, and its `value` is that accessor function. Return a replacement to wrap it. The `context.kind` is `"getter"` or `"setter"`, and the separate kind `"accessor"` belongs to fields declared with the `accessor` keyword. A setter decorator is the natural place for validation, because the replacement runs on every assignment:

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

Writing `d.level = -5` runs the replacement setter, which raises `-5` to `0` before it calls the original setter, so `d.level` reads back `0`. `7` is in range and passes through, so `d.level` reads `7`. The validation lives in one place, the decorator, and every assignment to `level` anywhere goes through it. `value.call(this, ...)` calls the original setter with the instance as `this`, the same pattern that the method wrapper used.

## Reading the context: what am I attached to?

Each decorator gets a `context` that describes the member. The shared fields are these:

- `kind`, which says what sort of member it is
- `name`, the name of the member
- `static`, which is `true` when the member is on the class instead of on instances
- `private`, which is `true` for a `#` member

One decorator can read these and adapt. Here one function is attached to a field, an instance method and a static method, and it prints what the context reports:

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

There are three lines, one for each decorated member. The order is not the source order. The runtime applies decorators in groups, with methods and accessors before fields and static members before instance members. So the static method `version` prints first, the instance method `run` next and the field `count` last. Read each line by its `kind`. `version` is a `method` with `static=true`, because it is declared `static version()`. `run` is an instance `method`, with `static=false`. `count` is a `field` that is neither static nor private. A decorator that behaves differently on static and instance members, or that only makes sense on a method, reads these fields to decide. Its parameter type, such as `ClassMethodDecoratorContext`, `ClassFieldDecoratorContext` or a union of them, is how the compiler checks which kinds it accepts.

```quiz
id: mfd-method-wrap
question: "A method decorator returns `function (...args) { log(); return value.apply(this, args) }`. Why `value.apply(this, args)` rather than `value(...args)`?"
options:
  - text: "To keep the instance, because `apply(this, args)` passes it as `this` along with all arguments"
    correct: true
  - "Because `value(...args)` does not exist in TypeScript"
  - "Because `apply` makes the method run at definition time"
  - "No reason, because both calls behave the same way"
explain: "The replacement function must call the original with the same `this` that the method would have had. `value.apply(this, args)` passes the current instance as the receiver and every argument, while a bare `value(...args)` would lose `this`."
```

```mistakes
- **Using an arrow function for the wrapper.** An arrow function keeps the surrounding `this`, not the instance, which is `TS2683`. Method and setter wrappers must be `function` expressions that pass `this` on with `apply` or `call`.
- **Returning something other than an initializer from a field decorator.** A field decorator returns a function `(initial) => stored`. Returning a string fails with `TS1270: Decorator function return type 'string' is not assignable to type 'void | ((this: User, value: string) => string)'.` Returning nothing leaves the field as written.
- **Expecting `value` to be the value of the field.** For a field decorator, `value` is `undefined`. The value exists only in each instance, inside the returned initializer.
- **Forgetting that the initializer runs for each instance.** A field initializer runs for every object built, not once, so keep it cheap.
```

## Practice

```task
id: mfd-default
title: Default a field and count method calls
goal: |
  Work in `~/lab/decorators-and-metadata/method-and-field-decorators`. Write
  `log.ts` with two decorators:

  - `defaulted` is a field decorator whose returned initializer replaces an
    empty string with the word `anon`. If `initial` is `""`, it stores
    `anon`, and otherwise it stores `initial`.
  - `counted` is a method decorator that wraps the method, so that each
    call prints `tick` before it runs the original.

  On a class `Bot`, apply `defaulted` to a `name = ""` field and `counted`
  to a `greet(): string` method that returns `hello ` followed by
  `this.name`. Construct a `new Bot()`, and call `greet()` twice, printing
  each result.

  One check runs `tsc --noEmit log.ts`, which must report no errors.
  Another looks for `@defaulted` and `@counted` in `log.ts`. The output of
  `tsx log.ts` must be exactly:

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
