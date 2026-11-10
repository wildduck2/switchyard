---
id: namespace-and-value-merging
title: "Namespace and value merging"
summary: "A namespace can merge with a function, a class, or an enum of the same name, which lets you hang extra members off a value — `greet.prefix`, `Point.origin`, `Color.hex` — the way the standard library gives `Array` both a callable form and static members. This lesson merges a namespace onto each of the three value kinds, runs the result, and explains why these files need `tsx` or a compile step rather than Node's bare type-stripping, which refuses a namespace outright."
minutes: 26
objectives:
  - "Merge a namespace with a function to add properties to the function value"
  - "Merge a namespace with a class to add static-style members and constants"
  - "Merge a namespace with an enum to attach helper functions"
  - "Explain that a namespace emits runtime code, unlike an interface"
  - "Run a namespace file with `tsx`, and know why `node file.ts` rejects it"
sources:
  - title: "TypeScript Handbook: Declaration Merging — Merging Namespaces with Classes, Functions, and Enums"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#merging-namespaces-with-classes-functions-and-enums
  - title: "TypeScript Handbook: Namespaces"
    url: https://www.typescriptlang.org/docs/handbook/namespaces.html
  - title: "Node.js: TypeScript type stripping"
    url: https://nodejs.org/api/typescript.html#type-stripping
resources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
    kind: docs
    note: "The merge table in this chapter lists exactly which pairs merge. Namespace-with-value is the row this lesson works through; the full module on namespaces is [[namespaces]]."
  - title: "Node.js: Modules — TypeScript"
    url: https://nodejs.org/api/typescript.html
    kind: reference
    note: "Why `node file.ts` strips types rather than compiling them, and the list of constructs — namespaces and enums among them — that stripping cannot handle because they emit real code."
---

## A value and a namespace, merged

Interface merging combines two *types*. A namespace is different — it is a **value** as well as a type, a container of real runtime members. When a namespace shares its name with a function, a class, or an enum, the two merge: the members you put in the namespace become properties hanging off that value. Start with a function and a namespace both named `greet`:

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

`greet` is callable — `greet("Ada")` — *and* it carries a property, `greet.prefix`, contributed by the namespace. The function body even reads its own `greet.prefix`. This is how a function gains namespaced extras without a separate object: the standard library's `Array` works the same way, callable as `Array(3)` and also holding `Array.isArray`. Only `export`ed namespace members become visible properties; anything unexported stays private to the namespace.

## Why this file needs tsx

Notice the command was `tsx`, not `node`. That is not a style choice. An interface erases to nothing, but a namespace **emits real JavaScript** — an object and assignments to build up its members. Node's built-in TypeScript support only *strips* type syntax; it cannot emit the code a namespace needs, so it refuses the file:

```console runnable
$ node greet.ts
```
```text
SyntaxError [ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX]: TypeScript namespace declaration is not supported in strip-only mode
```

`ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` is Node telling you the file contains a construct — here a namespace — that type-stripping cannot handle, because the construct turns into runtime code rather than vanishing. The two ways around it are `tsx` (which actually compiles, used above) or a real `tsc` build followed by running the emitted `.js`. Reach for `tsx` whenever a file uses a namespace, an enum, or other code-emitting TypeScript syntax.

```quiz
id: nv-why-tsx
question: "Why does `node greet.ts` fail with `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` when the file contains a namespace?"
options:
  - text: "A namespace emits real runtime code, and Node only strips type syntax rather than compiling it"
    correct: true
  - "Node cannot read `.ts` files at all"
  - "The namespace has a syntax error"
  - "Namespaces were removed from TypeScript"
explain: "Node's type-stripping removes annotations but emits nothing, so a construct that compiles to runtime code — a namespace, an enum — is unsupported. `tsx` or a `tsc` build compiles it properly."
```

## Merging onto a class and an enum

The same merge works with a class. Put constants and helpers that belong *to the type as a whole* in a namespace beside the class, and they become static-style members:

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

`Point` is both a constructor (`new Point(3, 4)`) and a container of `Point.origin` and `Point.distance`. The distance from `(3, 4)` to the origin is `5`. An enum merges the same way — attach helpers that operate on the enum's members:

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

`Color` holds its members (`Color.Green` is `"green"`) and now also a function, `Color.hex`, that lives in the merged namespace. In every case the rule is the same: the namespace's `export`ed members join the value, giving you one name that is both the thing and its toolbox. Enums emit runtime code too, which is the other reason this lesson runs everything through `tsx`.

```quiz
id: nv-what-merges
question: "A `namespace Point` is declared next to a `class Point`. What do its `export`ed members become?"
options:
  - text: "Static-style members on the class value, like `Point.origin` and `Point.distance`"
    correct: true
  - "Instance members available as `p.origin`"
  - "A separate, unrelated object also called `Point`"
  - "A compile error — a class and a namespace cannot share a name"
explain: "A namespace merges with a class of the same name, and its exported members attach to the class value as static-style members. Instance members come from the class body, not the namespace."
```

```mistakes
- **Running a namespace file with `node file.ts`.** It fails with `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`, because stripping cannot emit the namespace's runtime object. Use `tsx`, or `tsc` then run the `.js`.
- **Forgetting `export` inside the namespace.** An unexported member is private to the namespace and does not appear on the merged value. Only exported members merge out.
- **Expecting namespace members on an instance.** They attach to the value (`Point.origin`), not to instances (`p.origin`). For per-instance members, use the class body.
- **Reaching for namespace merging where a plain object would do.** A standalone `const helpers = { ... }` is simpler. Merge a namespace onto a value only when callers truly want one name for both.
```

## Practice

```task
id: nv-function-namespace
title: Hang a constant off a function
goal: |
  Work in `~/lab/declaration-merging-and-augmentation/counter`. Write `tick.ts` with a function `tick()` and a merged `namespace tick` that exports `const step = 2`. `tick()` should read `tick.step` and return it. Call `tick()` once and print `tick.step` once:

  ```
  2
  2
  ```

  Run it with `tsx` (a namespace cannot run under `node file.ts`).
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/counter
hints:
  - 'Declare `function tick(): number { return tick.step }`, then `namespace tick { export const step = 2 }`.'
  - 'Print `tick()` and then `tick.step`.'
  - 'Use `tsx tick.ts`; `node tick.ts` would reject the namespace.'
checks:
  - name: The function and its merged member both read 2
    run: cd /home/learner/lab/declaration-merging-and-augmentation/counter && tsx tick.ts
    expect: |
      2
      2
  - name: It merges a namespace onto the function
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
title: Confirm node strip-mode rejects a namespace
goal: |
  Still in `~/lab/declaration-merging-and-augmentation/counter`, reuse a namespace file and confirm that Node's type-stripping refuses it. Write `box.ts` with any `namespace Box { export const n = 1 }` plus a `console.log(Box.n)`, then run it with `node box.ts` and confirm the error mentions `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`.
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/counter
hints:
  - 'Any file containing a `namespace` triggers the error under `node`.'
  - 'Capture both streams: `node box.ts 2>&1`.'
  - 'Grep the output for `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`.'
checks:
  - name: node strip-mode rejects the namespace
    run: cd /home/learner/lab/declaration-merging-and-augmentation/counter && node box.ts 2>&1 | grep -q 'ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX' && echo rejected
    expect: rejected
  - name: The same file runs under tsx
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
