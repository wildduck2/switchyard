---
id: arrow-functions-and-this
title: "Arrow functions and this"
summary: "An arrow function has no `this` of its own. An ordinary function gets a new `this` on every call, but an arrow function uses the `this` of the scope where it was written, so a callback written as an arrow function inside a method keeps the method's `this`. This lesson shows a callback that loses its `this`, which `strict` catches as `TS2683`, and fixes it with an arrow function. Then it uses an arrow function in a class field to make a method that stays bound even when it is taken off its object."
minutes: 25
objectives:
  - "Explain that an arrow function takes `this` from its surrounding scope, not from the call site"
  - "Fix a callback that loses its `this` by writing it as an arrow function"
  - "Read the `TS2683` error for a `this` with an implicit `any` type"
  - "Use an arrow function in a class field as a method that stays bound when detached"
  - "Know when not to use an arrow function, for object methods and for methods a subclass overrides"
sources:
  - title: "MDN: Arrow Function Expressions"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Functions/Arrow_functions
  - title: "TypeScript Handbook: Classes (Arrow Functions)"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#arrow-functions
  - title: "MDN: this (Callbacks)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/this#callbacks
resources:
  - title: "TSConfig Reference: noImplicitThis"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitThis
    kind: reference
    note: "The option that reports a `this` with an implied `any` type, which is the `TS2683` error in this lesson. `strict` turns it on."
  - title: "MDN: Public Class Fields"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/Public_class_fields
    kind: reference
    note: "The page explains that a field initializer is evaluated each time a new instance is created, with `this` set to that instance. That is why an arrow function in a class field captures the right `this` and stays bound."
---

## An arrow function has no `this` of its own

Every rule from the how-this-is-bound lesson was about ordinary functions, which get a new `this` on each call. An arrow function has no `this` binding of its own. A `this` inside it refers to the `this` of the enclosing scope, which is fixed where the arrow function is written and never changes with how it is called later. That difference is what a callback needs. In the next file, a callback written with `function` and passed to `forEach` gets its own `this`, which is not the method's `this`, and `strict` refuses to compile it:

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

The position `(5,7)` points at the `this` in `this.seconds` on line 5. The callback `function (n) { … }` is an ordinary function, so it has its own `this`, decided when `forEach` calls it, and that is not the `Timer` instance. TypeScript cannot give that `this` a type. `strict` turns on `noImplicitThis`, so it is an error instead of a silent `any`. In plain JavaScript, the same code would throw only when the method ran, because `forEach` calls the callback with `this` as `undefined`.

## The arrow function fixes it

Rewrite the callback as an arrow function. It has no `this` of its own, so the `this` inside it is the `this` of the `start` method, which is the `Timer` instance, and the code compiles and runs:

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

`(n) => { this.seconds += n }` takes `this` from `start`, where it is written. When `forEach` calls the arrow function three times, `this` stays the `Timer` instance each time, so `seconds` adds up `1 + 2 + 3` and the program prints `6`. The arrow function ignores the call site rules, and that is what makes it work here. This is why callbacks, promise handlers and event listeners inside methods are almost always arrow functions.

```quiz
id: afat-capture
question: "Inside a method, you pass a callback to `.map()`. Why does writing it as an arrow function keep `this` pointing at the instance?"
options:
  - text: "The arrow function uses the method's `this`, because it has no `this` of its own"
    correct: true
  - "`.map()` passes the instance as `this`, because it treats arrow functions differently from other functions"
  - "The arrow function copies the instance into a hidden variable, because it runs at call time"
  - "The arrow function runs in strict mode, because ordinary functions never do"
explain: "An arrow function takes `this` lexically, from the scope around it where it is defined. The method's `this` is the instance, so the arrow function sees the instance. A callback written with `function` would get its own `this` from the call site instead."
```

## A method that stays bound

A class field initializer runs once for each instance, when the object is built. So if you assign an arrow function to a field, its `this` is captured when the object is constructed, and it stays correct even when the method is taken off the object and called alone. This fixes the detached method bug from the how-this-is-bound lesson:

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

`greet = () => { … }` is a field, not a normal method, so each `Greeter` gets its own `greet` arrow function when it is constructed, with `this` captured as that instance. `loose()` is a plain call that would normally lose `this`, but it still prints `hi Ada`, because the arrow function never had a `this` from the call site to lose. There is a cost. A field arrow function lives on each instance instead of once on the prototype, which the-prototype-chain and classes-over-prototypes lessons cover. It takes a little memory for each object, and a subclass cannot override it with a method. For a handler that you pass around, the cost is usually worth it.

```quiz
id: afat-field-vs-method
question: "What is one real difference between a field arrow function (`greet = () => {}`) and an ordinary method (`greet() {}`)?"
options:
  - text: "The field arrow function stays bound when detached, because each instance gets its own copy with `this` captured, while the shared method takes `this` from the call site"
    correct: true
  - "There is no difference, because both compile to the same JavaScript"
  - "The ordinary method cannot read `this`, because only arrow functions can"
  - "The field arrow function cannot take parameters, because a field holds a value"
explain: "A field arrow function is built for each instance when it is constructed, with `this` captured, so it survives being passed around. It costs one copy per object, and a subclass cannot override it with a method. An ordinary method is shared on the prototype and gets `this` from the call site, so a detached reference loses it."
```

```mistakes
- **Using an arrow function as an object method that needs `this`.** `const o = { n: 1, get: () => this.n }` captures the outer `this`, not `o`. At the top level of a module, that `this` is `undefined`, so `tsc` reports `TS2532` and the call throws. A method that should see its object must be an ordinary method.
- **Writing a method as a field arrow function when a subclass should override it.** A field arrow function is on each instance, not on the prototype. A subclass that declares `greet()` as a method gets `TS2425`, and at runtime the field still wins. Calling it as `super.greet()` is `TS2855`.
- **Using `.bind(this)` when an arrow function is simpler.** Inside a method, an arrow function callback already has the method's `this`, so it needs no `bind`.
- **Forgetting that an arrow function ignores `call`, `apply` and `bind`.** None of them can change the `this` of an arrow function, because it is fixed where the function is defined. That helps here, but it surprises you if you expect to point it at another object.
```

## Practice

```task
id: afat-fix-callback
title: Fix a lost-this callback with an arrow
goal: |
  Work in `~/lab/this-prototypes-and-mixins`. Write `sum.ts` with two parts:

  - A class `Adder` with a field `total = 0` and a method `addAll(nums: number[])` that calls `nums.forEach(...)`. The callback does `this.total += n`, and it is an arrow function, so `this` stays the instance.
  - An `Adder` that calls `addAll([10, 20, 30])`, and a `console.log` that prints its `total`.

  The output of `tsx sum.ts` must be exactly:

  ```
  60
  ```

  A second check looks for `=>` in `sum.ts`.
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'A callback written with `function` gives `TS2683`, so use the arrow function `(n) => { this.total += n }`.'
  - 'The arrow captures `this` from `addAll`, which is the `Adder` instance.'
  - 'Run it with `tsx sum.ts`.'
checks:
  - name: The arrow callback accumulates into the instance
    run: cd /home/learner/lab/this-prototypes-and-mixins && tsx sum.ts
    expect: |
      60
  - name: The callback is an arrow function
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
  Work in `~/lab/this-prototypes-and-mixins`. Write `handler.ts` with two parts:

  - A class `Button` with a field `label = "OK"` and a method written as a field arrow function, `onClick = () => "clicked " + this.label`.
  - A `Button`, a plain variable that holds a copy of its `onClick`, and a `console.log` that prints the result of calling that copy. It still returns the right string, because the arrow function captured `this` when the object was built.

  The output of `tsx handler.ts` must be exactly:

  ```
  clicked OK
  ```
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'Write the method as the field arrow function `onClick = () => "clicked " + this.label`.'
  - 'Detach it with `const fn = button.onClick`, then call `fn()`.'
  - 'A field arrow function stays bound, so the detached call still sees `this.label`.'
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
