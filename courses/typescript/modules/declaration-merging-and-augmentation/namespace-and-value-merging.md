---
id: namespace-and-value-merging
title: "Namespace and value merging"
summary: "A namespace can merge with a function, a class or an enum of the same name. The merge adds members to the value, such as `greet.prefix`, `Point.origin` and `Color.hex`, so one name is both callable and a container, the shape that `Array` has with `Array(3)` and `Array.isArray`. This lesson merges a namespace with each of the three kinds of value and runs the result. It explains why these files need `tsx` or a compile step, because Node's type stripping refuses a namespace with runtime code."
minutes: 26
objectives:
  - "Merge a namespace with a function to add properties to the function value"
  - "Merge a namespace with a class to add constants and functions to the class value"
  - "Merge a namespace with an enum to add helper functions to it"
  - "Explain that a namespace emits runtime code, unlike an interface"
  - "Run a file with a namespace with `tsx`, and explain why `node file.ts` rejects it"
sources:
  - title: "TypeScript Handbook: Declaration Merging (Merging Namespaces with Classes, Functions, and Enums)"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#merging-namespaces-with-classes-functions-and-enums
  - title: "TypeScript Handbook: Namespaces"
    url: https://www.typescriptlang.org/docs/handbook/namespaces.html
  - title: "Node.js: TypeScript type stripping"
    url: https://nodejs.org/api/typescript.html#type-stripping
resources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
    kind: docs
    note: "The handbook chapter on declaration merging. Its first table shows which declarations create a namespace, a type or a value, and its section on merging namespaces with classes, functions and enums is the one that this lesson follows."
  - title: "Node.js: Modules (TypeScript)"
    url: https://nodejs.org/api/typescript.html
    kind: reference
    note: "The Node.js page on running TypeScript. It explains that `node file.ts` removes types instead of compiling them, and it lists the features that need a transformation, such as enums and namespaces with runtime code."
---

## A value and a namespace, merged

Interface merging combines two types. A namespace is different, because it creates a value, an object with real members at runtime. When a namespace shares its name with a function, a class or an enum, the two merge, and the members that you put in the namespace become properties of that value. [[namespaces]] covers namespaces on their own. Start with a function and a namespace that are both named `greet`:

```console runnable
$ mkdir -p ~/lab/declaration-merging-and-augmentation/ns

$ cd ~/lab/declaration-merging-and-augmentation/ns

$ cat > greet.ts <<'EOF'
function greet(name: string): string {
  return `${greet.prefix}, ${name}`
}
namespace greet {
  export const prefix = "Hello"
}
console.log(greet("Ada"))
console.log(greet.prefix)
EOF

$ tsx greet.ts
Hello, Ada
Hello
```

`greet` is callable, as in `greet("Ada")`, and it also has a property, `greet.prefix`, that comes from the namespace. The function body reads its own `greet.prefix`, so the first line is `Hello, Ada` and the second line is the prefix alone. A function with properties is ordinary JavaScript. `Array` is one, callable as `Array(3)` and holding `Array.isArray`, and the standard library types it with an interface, `ArrayConstructor`, that has both call signatures and properties. A merge with a namespace is how you declare the same shape for a function of your own. Only the members that the namespace exports become properties, and a member without `export` stays private to the namespace.

## Why this file needs tsx

The command was `tsx`, not `node`, and that is not a style choice. An interface erases to nothing, but a namespace emits real JavaScript, an object and the assignments that add its members. Node's built-in TypeScript support only removes type syntax. It cannot emit the code that a namespace needs, so it refuses the file:

```console runnable
$ node greet.ts
```
```text
SyntaxError [ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX]: TypeScript namespace declaration is not supported in strip-only mode
```

Node prints the file name and line number, the lines of the namespace marked with `>`, the error line shown here and a stack trace. The error line is the one that matters. `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` means that the file contains a construct, here a namespace, that removing types cannot handle, because the construct turns into runtime code instead of disappearing. A namespace that contains only types is fine. There are two ways around the error, `tsx`, which compiles the file before it runs it, and a `tsc` build followed by running the emitted `.js` file. Use `tsx` whenever a file uses a namespace with runtime code, an enum or other TypeScript syntax that emits code.

```quiz
id: nv-why-tsx
question: "Why does `node greet.ts` fail with `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` when the file contains a namespace?"
options:
  - text: "A namespace emits real runtime code, and Node only removes type syntax instead of compiling it"
    correct: true
  - "Node cannot read `.ts` files at all, so every TypeScript file fails"
  - "The namespace has a syntax error, so any tool would reject the file"
  - "Namespaces were removed from TypeScript, so Node reports them as unsupported"
explain: "Node's type stripping removes annotations but emits no new code, so a construct that compiles to runtime code, such as a namespace or an enum, is unsupported. `tsx` or a `tsc` build compiles it properly."
```

## Merging onto a class and an enum

The same merge works with a class. Put constants and helpers that belong to the class as a whole in a namespace beside it, and they become properties of the class value, as static members are:

```console runnable
$ cat > shape.ts <<'EOF'
class Point {
  x: number
  y: number
  constructor(x: number, y: number) {
    this.x = x
    this.y = y
  }
}
namespace Point {
  export const origin = new Point(0, 0)
  export function distance(a: Point, b: Point): number {
    return Math.hypot(a.x - b.x, a.y - b.y)
  }
}
const p = new Point(3, 4)
console.log(Point.distance(p, Point.origin))
EOF

$ tsx shape.ts
5
```

`Point` is both a constructor, as in `new Point(3, 4)`, and a container for `Point.origin` and `Point.distance`. `Math.hypot` returns the length of the line between the two points, and the distance from `(3, 4)` to the origin is `5`. A `static` member in the class body gives the same result for a class that you write yourself. An enum merges the same way. Attach helpers that work on the members of the enum:

```console runnable
$ cat > color.ts <<'EOF'
enum Color {
  Red = "red",
  Green = "green",
}
namespace Color {
  export function hex(c: Color): string {
    return c === Color.Red ? "#f00" : "#0f0"
  }
}
console.log(Color.Green)
console.log(Color.hex(Color.Red))
EOF

$ tsx color.ts
green
#f00
```

`Color` holds its members, so `Color.Green` is `"green"`, and now it also holds a function, `Color.hex`, from the merged namespace. `Color.hex(Color.Red)` returns `"#f00"`. In every case the rule is the same. The exported members of the namespace join the value, so one name gives you both the value and its helpers. Enums emit runtime code too, which is the other reason why this lesson runs everything with `tsx`.

```quiz
id: nv-what-merges
question: "A `namespace Point` is declared next to a `class Point`. What do its `export`ed members become?"
options:
  - text: "Properties of the class value, such as `Point.origin` and `Point.distance`, which work like static members"
    correct: true
  - "Instance members, available as `p.origin`, because the namespace extends the class body"
  - "A separate object also called `Point`, because a namespace never merges with a class"
  - "A compile error, because a class and a namespace cannot share a name"
explain: "A namespace merges with a class of the same name, and its exported members become properties of the class value, which work like static members. Instance members come from the class body, not from the namespace."
```

```mistakes
- **Running a file with a namespace with `node file.ts`.** It fails with `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`, because removing types cannot emit the runtime object of the namespace. Use `tsx`, or build with `tsc` and run the `.js` file.
- **Forgetting `export` inside the namespace.** A member without `export` is private to the namespace and does not appear on the merged value. Only exported members become properties.
- **Expecting namespace members on an instance.** They belong to the class value, as in `Point.origin`, not to instances, as in `p.origin`. For members on each instance, use the class body.
- **Using a namespace merge where a plain object would do.** A separate `const helpers = { ... }` is simpler. Merge a namespace with a value only when callers need one name for both.
```

## Practice

```task
id: nv-function-namespace
title: Hang a constant off a function
goal: |
  Work in `~/lab/declaration-merging-and-augmentation/counter`. Write `tick.ts` with a function `tick(): number` that returns `tick.step` and a merged `namespace tick` that exports `const step = 2`. Print the result of `tick()`, and then print `tick.step`.

  A namespace cannot run with `node file.ts`, so the check runs the file with `tsx`. It also looks for `namespace tick` in the file, and the output of `tsx tick.ts` must be exactly:

  ```
  2
  2
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/counter
hints:
  - 'Declare `function tick(): number { return tick.step }`, then `namespace tick { export const step = 2 }`.'
  - 'Print `tick()` and then `tick.step`.'
  - 'Use `tsx tick.ts`, because `node tick.ts` rejects the namespace.'
checks:
  - name: The function and its merged member both print 2
    run: cd /home/learner/lab/declaration-merging-and-augmentation/counter && tsx tick.ts
    expect: |
      2
      2
  - name: It merges a namespace with the function
    run: cd /home/learner/lab/declaration-merging-and-augmentation/counter && grep -q 'namespace tick' tick.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/declaration-merging-and-augmentation/counter
  cat > tick.ts <<'EOF'
  function tick(): number {
    return tick.step
  }
  namespace tick {
    export const step = 2
  }
  console.log(tick())
  console.log(tick.step)
  EOF
  tsx tick.ts
```

```task
id: nv-strip-mode-fails
title: Confirm that Node rejects a namespace
goal: |
  Work in `~/lab/declaration-merging-and-augmentation/counter`. Write `box.ts` with a namespace `namespace Box { export const n = 1 }` and a call `console.log(Box.n)`.

  The first check runs `node box.ts`, and its output must mention `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`. The second check runs `tsx box.ts`, and its output must be `1`.
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/counter
hints:
  - 'A namespace with runtime code triggers the error under `node`.'
  - 'Capture both output streams with `node box.ts 2>&1`.'
  - 'Search the output for `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` with `grep`.'
checks:
  - name: node rejects the namespace
    run: cd /home/learner/lab/declaration-merging-and-augmentation/counter && node box.ts 2>&1 | grep -q 'ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX' && echo rejected
    expect: rejected
  - name: The same file runs with tsx
    run: cd /home/learner/lab/declaration-merging-and-augmentation/counter && tsx box.ts
    expect: '1'
solution: |
  cd ~/lab/declaration-merging-and-augmentation/counter
  cat > box.ts <<'EOF'
  namespace Box {
    export const n = 1
  }
  console.log(Box.n)
  EOF
  node box.ts 2>&1 | grep -q 'ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX' && echo rejected
  tsx box.ts
```
