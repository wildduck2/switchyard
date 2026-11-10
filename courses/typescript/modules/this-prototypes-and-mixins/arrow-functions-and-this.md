---
id: arrow-functions-and-this
title: "Arrow functions and this"
summary: "An arrow function has no `this` of its own. Instead of getting a fresh `this` on every call like an ordinary function, it permanently captures the `this` of the scope it was written in — so a callback written as an arrow inside a method keeps the method's `this`. This lesson shows the classic lost-`this` callback bug (which TypeScript's strict mode catches as `TS2683`), fixes it with an arrow, and uses a class-field arrow to make a method that stays bound even when pulled off its object."
minutes: 25
objectives:
  - "Explain that an arrow captures `this` from its surrounding scope, not the call site"
  - "Fix a lost-`this` callback by writing it as an arrow"
  - "Read the `TS2683` error that flags an implicit-`any` `this`"
  - "Use a class-field arrow method that stays bound when detached"
  - "Know when NOT to use an arrow — object methods and prototype methods"
sources:
  - title: "MDN: Arrow functions"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Functions/Arrow_functions
  - title: "TypeScript Handbook: Arrow Functions and this"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#arrow-functions
  - title: "MDN: noImplicitThis context"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/this#callbacks
resources:
  - title: "TypeScript: noImplicitThis"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitThis
    kind: reference
    note: "The strict-family option that turns an untyped `this` inside a plain-function callback into the `TS2683` error this lesson relies on. On by default under `strict`."
  - title: "MDN: Class fields"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/Public_class_fields
    kind: reference
    note: "How a class field initializer runs once per instance at construction — the mechanism that makes a class-field arrow method capture `this` and stay bound."
---

## An arrow has no this of its own

Every rule from the previous lesson was about ordinary functions, which receive a fresh `this` on each call. An **arrow function** opts out entirely: it has no `this` binding of its own, so a mention of `this` inside it reaches outward to the `this` of the enclosing scope — fixed once, where the arrow is written, and never changed by how the arrow is later called. That one difference is exactly what a callback needs. Here is the bug it solves. A regular-function callback passed to `forEach` gets its own `this`, which is not the method's `this` — and TypeScript's strict mode refuses to let it compile:

```console runnable
$ cd ~/lab/this-prototypes-and-mixins

$ cat > broken.ts <<'EOF'
class Timer {
  seconds = 0
  start() {
    [1, 2, 3].forEach(function (n) {
      this.seconds += n
    })
  }
}
EOF

$ tsc --noEmit broken.ts
broken.ts(5,7): error TS2683: 'this' implicitly has type 'any' because it does not have a type annotation.
```

`TS2683` points at `this.seconds` on line 5. The callback `function (n) { … }` is an ordinary function, so it has its own `this`, decided when `forEach` calls it — which is *not* the `Timer` instance. TypeScript cannot give that `this` a type, so under `strict` (which turns on `noImplicitThis`) it is an error rather than a silent `any` that would blow up at runtime. The compiler caught a bug that, in plain JavaScript, would have thrown only when the method ran.

## The arrow fixes it

Rewrite the callback as an arrow. It has no `this` of its own, so `this` inside it is the `start` method's `this` — the `Timer` instance — and the code both compiles and runs:

```console runnable
$ cat > timer.ts <<'EOF'
class Timer {
  seconds = 0
  start() {
    [1, 2, 3].forEach((n) => {
      this.seconds += n
    })
  }
}

const t = new Timer()
t.start()
console.log(t.seconds)
EOF

$ tsx timer.ts
6
```

`(n) => { this.seconds += n }` captures `this` from `start`, where it is written. When `forEach` calls the arrow three times, `this` stays the `Timer` instance each time, so `seconds` accumulates 1 + 2 + 3 and prints `6`. The arrow ignores the call-site rules completely — that is the whole point. This is why callbacks, promise handlers, and event listeners inside methods are almost always arrows.

```quiz
id: afat-capture
question: "Inside a method, you pass a callback to `.map()`. Why does writing it as an arrow keep `this` pointing at the instance?"
options:
  - text: "An arrow has no `this` of its own, so `this` resolves to the method's `this` where the arrow was written"
    correct: true
  - "`.map()` passes the instance as `this` to arrows but not to regular functions"
  - "Arrows copy the instance into a hidden variable at call time"
  - "Arrows run in strict mode and regular functions do not"
explain: "An arrow captures `this` lexically — from the surrounding scope at definition time. The method's `this` is the instance, so the arrow sees the instance. A regular-function callback would get its own call-site `this` instead."
```

## A method that stays bound

Because a class-field initializer runs once per instance when the object is built, assigning an arrow to a field makes a method whose `this` is captured at construction — and therefore stays correct even when the method is pulled off the object and called alone. This is the clean fix for the detached-method bug from the last lesson:

```console runnable
$ cat > field-arrow.ts <<'EOF'
class Greeter {
  name = "Ada"
  // a class-field arrow captures this at construction time
  greet = () => {
    return "hi " + this.name
  }
}

const g = new Greeter()
const loose = g.greet // detached, but still bound
console.log(loose())
EOF

$ tsx field-arrow.ts
hi Ada
```

`greet = () => { … }` is a field, not a normal method, so each `Greeter` gets its own `greet` arrow built in its constructor, with `this` captured as that instance. Copying it into `loose` and calling `loose()` — a plain call that would normally lose `this` — still prints `hi Ada`, because the arrow never had a call-site `this` to lose. The trade-off: a field arrow lives on each instance rather than once on the prototype (the subject of the next two lessons), so it costs a little memory per object and cannot be overridden through the prototype. For a handler you pass around, that trade is usually worth it.

```quiz
id: afat-field-vs-method
question: "What is one real difference between a class-field arrow (`greet = () => {}`) and an ordinary method (`greet() {}`)?"
options:
  - text: "The field arrow is created per instance and stays bound when detached; the method lives once on the prototype and loses `this` when detached"
    correct: true
  - "There is no difference; they compile identically"
  - "The ordinary method cannot read `this` at all"
  - "The field arrow cannot take parameters"
explain: "A field arrow is built per instance at construction, capturing `this`, so it survives being passed around — at the cost of one copy per object and no prototype override. An ordinary method is shared on the prototype and binds `this` by call site, so a detached reference loses it."
```

```mistakes
- **Using an arrow as an object method that needs `this`.** `const o = { n: 1, get: () => this.n }` captures the *outer* `this` (not `o`), so `this.n` is wrong. A method that should see its object must be a regular function.
- **Writing a prototype method as an arrow when you want it shared.** A field arrow is per-instance; it is not on the prototype and cannot be overridden by a subclass through the prototype chain.
- **Reaching for `.bind(this)` when an arrow is simpler.** Inside a method, an arrow callback captures `this` for free — no `bind` needed.
- **Forgetting an arrow ignores `call`/`apply`.** You cannot change an arrow's `this` with `call`, `apply`, or `bind`; it is fixed at definition. That is a feature here, but a surprise if you expected to re-point it.
```

## Practice

```task
id: afat-fix-callback
title: Fix a lost-this callback with an arrow
goal: |
  Work in `~/lab/this-prototypes-and-mixins`. Write `sum.ts` with a class `Adder` that has a field `total = 0` and a method `addAll(nums: number[])` which calls `nums.forEach(...)` and, in the callback, does `this.total += n`. Write the callback as an **arrow** so `this` stays the instance. After `addAll([10, 20, 30])`, print `this.total`.

  The output must be exactly:

  ```
  60
  ```
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'A regular-function callback would be `TS2683`; use an arrow `(n) => { this.total += n }`.'
  - 'The arrow captures `this` from `addAll`, which is the `Adder` instance.'
  - 'Run it with `tsx sum.ts`.'
checks:
  - name: The arrow callback accumulates into the instance
    run: cd /home/learner/lab/this-prototypes-and-mixins && tsx sum.ts
    expect: |
      60
  - name: The callback is an arrow, not a regular function
    run: cd /home/learner/lab/this-prototypes-and-mixins && grep -qE '=>' sum.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/this-prototypes-and-mixins
  cat > sum.ts <<'EOF'
  class Adder {
    total = 0
    addAll(nums: number[]) {
      nums.forEach((n) => {
        this.total += n
      })
    }
  }

  const a = new Adder()
  a.addAll([10, 20, 30])
  console.log(a.total)
  EOF
  tsx sum.ts
```

```task
id: afat-stays-bound
title: A handler that survives being detached
goal: |
  Still in `~/lab/this-prototypes-and-mixins`, write `handler.ts` with a class `Button` that has a field `label = "OK"` and a **class-field arrow** method `onClick = () => "clicked " + this.label`. Create a `Button`, copy `onClick` into a plain variable (detaching it), and call the detached copy. It must still return the right string because the arrow captured `this` at construction.

  Print the detached call's result. The output must be exactly:

  ```
  clicked OK
  ```
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'Write the method as a field arrow: `onClick = () => "clicked " + this.label`.'
  - 'Detach it: `const fn = button.onClick`, then call `fn()`.'
  - 'A field arrow stays bound, so the detached call still sees `this.label`.'
checks:
  - name: The detached arrow method stays bound
    run: cd /home/learner/lab/this-prototypes-and-mixins && tsx handler.ts
    expect: |
      clicked OK
solution: |
  cd ~/lab/this-prototypes-and-mixins
  cat > handler.ts <<'EOF'
  class Button {
    label = "OK"
    onClick = () => "clicked " + this.label
  }

  const button = new Button()
  const fn = button.onClick
  console.log(fn())
  EOF
  tsx handler.ts
```
